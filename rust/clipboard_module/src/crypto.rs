//! 剪切板端到端加密：HKDF-SHA256 密钥派生 + AES-256-GCM 认证加密。
//!
//! 密钥只存在于客户端，节点只存密文、随机数（nonce）与最小元数据。
//! 手工实现 HKDF-SHA256（RFC 5869）避免额外引入 crate，便于客户端原生壳按同一向量实现。

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256};

use crate::types::NONCE_LEN;

type HmacSha256 = Hmac<Sha256>;

/// HKDF 固定盐与上下文信息：改动会导致旧历史不可解密，必须保持稳定。
const KEY_SALT: &[u8] = b"slimeworks-clipboard-v1";
const KEY_INFO: &[u8] = b"clipboard-e2e-aes-256-gcm";
const AAD_PREFIX: &str = "slimeworks-clipboard-v1";

/// 从节点共享凭据（授权码明文，客户端侧持有）派生 32 字节剪切板密钥。
pub fn derive_key(secret: &str) -> [u8; 32] {
    // HKDF-Extract: PRK = HMAC(salt, IKM)
    let mut extract = <HmacSha256 as Mac>::new_from_slice(KEY_SALT).expect("HMAC 密钥长度合法");
    extract.update(secret.as_bytes());
    let prk = extract.finalize().into_bytes();
    // HKDF-Expand: T(1) = HMAC(PRK, info || 0x01)，输出恰好 32 字节
    let mut expand = <HmacSha256 as Mac>::new_from_slice(&prk).expect("HMAC 密钥长度合法");
    expand.update(KEY_INFO);
    expand.update(&[0x01]);
    let okm = expand.finalize().into_bytes();
    let mut key = [0u8; 32];
    key.copy_from_slice(&okm[..32]);
    key
}

/// 关联数据：把条目 ID 与类型绑定进认证标签，防止密文被跨条目挪用。
pub fn aad(item_id: &str, kind: &str) -> Vec<u8> {
    format!("{AAD_PREFIX}|{item_id}|{kind}").into_bytes()
}

/// 使用指定 nonce 加密（确定性入口，供黄金向量测试使用）。
pub fn encrypt_with_nonce(
    key: &[u8; 32],
    nonce: &[u8; NONCE_LEN],
    item_id: &str,
    kind: &str,
    plaintext: &[u8],
) -> Result<Vec<u8>, String> {
    let cipher = Aes256Gcm::new_from_slice(key).map_err(|_| "剪切板密钥无效".to_string())?;
    cipher
        .encrypt(
            Nonce::from_slice(nonce),
            Payload {
                msg: plaintext,
                aad: &aad(item_id, kind),
            },
        )
        .map_err(|_| "剪切板内容加密失败".to_string())
}

/// 随机 nonce 加密：返回 `(nonce, 密文含 16 字节认证标签)`。
pub fn encrypt(
    key: &[u8; 32],
    item_id: &str,
    kind: &str,
    plaintext: &[u8],
) -> Result<([u8; NONCE_LEN], Vec<u8>), String> {
    let mut nonce = [0u8; NONCE_LEN];
    use aes_gcm::aead::rand_core::RngCore;
    aes_gcm::aead::OsRng
        .try_fill_bytes(&mut nonce)
        .map_err(|_| "生成剪切板随机数失败".to_string())?;
    let ciphertext = encrypt_with_nonce(key, &nonce, item_id, kind, plaintext)?;
    Ok((nonce, ciphertext))
}

/// 解密并校验关联数据；密钥不匹配或密文被篡改均返回错误。
pub fn decrypt(
    key: &[u8; 32],
    nonce: &[u8; NONCE_LEN],
    item_id: &str,
    kind: &str,
    ciphertext: &[u8],
) -> Result<Vec<u8>, String> {
    let cipher = Aes256Gcm::new_from_slice(key).map_err(|_| "剪切板密钥无效".to_string())?;
    cipher
        .decrypt(
            Nonce::from_slice(nonce),
            Payload {
                msg: ciphertext,
                aad: &aad(item_id, kind),
            },
        )
        .map_err(|_| "剪切板条目解密失败：密钥不匹配或密文损坏".to_string())
}

/// 内容 SHA-256（明文），用于去重与完整性校验。
pub fn sha256_hex(data: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(data);
    hasher
        .finalize()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 加解密往返且篡改与错密钥失败() {
        let key = derive_key("node-secret-abc");
        let (nonce, ct) = encrypt(&key, "item-0001", "text", "你好，史莱姆".as_bytes()).unwrap();
        let plain = decrypt(&key, &nonce, "item-0001", "text", &ct).unwrap();
        assert_eq!(plain, "你好，史莱姆".as_bytes());

        // 关联数据不匹配（跨条目挪用）失败
        assert!(decrypt(&key, &nonce, "item-0002", "text", &ct).is_err());
        // 类型不匹配失败
        assert!(decrypt(&key, &nonce, "item-0001", "image", &ct).is_err());
        // 错误密钥失败
        let other = derive_key("node-secret-xyz");
        assert!(decrypt(&other, &nonce, "item-0001", "text", &ct).is_err());
        // 密文篡改失败
        let mut tampered = ct.clone();
        tampered[0] ^= 0xff;
        assert!(decrypt(&key, &nonce, "item-0001", "text", &tampered).is_err());
    }

    #[test]
    fn 确定性加解密向量与Flutter侧一致() {
        let key = derive_key("slimeworks-test-secret");
        let nonce = [0u8, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
        let ct = encrypt_with_nonce(&key, &nonce, "item-0001", "text", "你好，史莱姆".as_bytes())
            .unwrap();
        let hex: String = ct.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(
            hex,
            "23b9501736f6d1688b4a7696a9e4aa968d14910ee6e3fdc58e08c41b84a87d9bc4c2"
        );
        assert_eq!(
            sha256_hex("你好，史莱姆".as_bytes()),
            "437699dd54662804f5acc5534a57ea9b0a068374579a84ec3fadf978f2d09215"
        );
        assert_eq!(
            decrypt(&key, &nonce, "item-0001", "text", &ct).unwrap(),
            "你好，史莱姆".as_bytes()
        );
    }

    #[test]
    fn 黄金向量固定以便客户端跨语言对齐() {
        // 该向量同时固化在 Flutter 侧测试中，保证 Dart 与 Rust 派生/加密完全一致。
        let key = derive_key("slimeworks-test-secret");
        let key_hex: String = key.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(
            key_hex,
            "9890cf45c375b3b7cfb2a1f665046b38444301618c095e7f848ff0001f265136"
        );
    }
}

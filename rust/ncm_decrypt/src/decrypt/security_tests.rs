use super::*;
use aes::cipher::{BlockEncrypt, KeyInit};
use aes::Aes128;

fn pkcs7_pad(data: &[u8]) -> Vec<u8> {
    let pad = 16 - (data.len() % 16);
    let mut out = data.to_vec();
    out.resize(data.len() + pad, pad as u8);
    out
}

fn encrypt_key_blob(key: &[u8]) -> Vec<u8> {
    let mut plain = b"neteasecloudmusic".to_vec();
    plain.extend_from_slice(key);
    let cipher = Aes128::new_from_slice(&CORE_KEY).unwrap();
    let mut encrypted = Vec::new();
    for chunk in pkcs7_pad(&plain).chunks(16) {
        let mut block = [0u8; 16];
        block.copy_from_slice(chunk);
        cipher.encrypt_block((&mut block).into());
        encrypted.extend_from_slice(&block);
    }
    encrypted.iter().map(|b| b ^ 0x64).collect()
}

#[test]
fn decrypt_audio_rejects_empty_and_short_key_without_panic() {
    assert!(decrypt_audio(b"audio-data", b"").is_err());
    assert!(decrypt_audio(b"audio-data", b"1234567").is_err());
    // 合法长度密钥仍可正常往返
    let key = b"0123456789abcdef";
    let encrypted = decrypt_audio(b"audio-data", key).unwrap();
    assert_eq!(decrypt_audio(&encrypted, key).unwrap(), b"audio-data");
}

#[test]
fn decrypt_key_rejects_empty_and_short_rc4_key() {
    // 原始 key 数据为空：直接拒绝
    assert!(decrypt_key(&[]).is_err());
    // 合法前缀但后缀密钥为空 / 过短：必须返回错误而不是让后续 RC4 除零
    let empty_key = decrypt_key(&encrypt_key_blob(b"")).unwrap_err().to_string();
    assert!(empty_key.contains("过短"), "got: {empty_key}");
    let short_key = decrypt_key(&encrypt_key_blob(b"short")).unwrap_err().to_string();
    assert!(short_key.contains("过短"), "got: {short_key}");
    // 达到最小长度的密钥仍可解出
    assert_eq!(decrypt_key(&encrypt_key_blob(b"12345678")).unwrap(), b"12345678");
}

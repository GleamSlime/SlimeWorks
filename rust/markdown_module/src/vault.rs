//! 文件夹静态加密的密钥包装与分块文件信封。
//!
//! 索引中的 VaultRecord 只包含 Argon2id 参数、盐和被 KEK 包装的 DEK。
//! 文件头允许公开长度与 vault 标识；正文、附件文件名以外的内容仍由调用方保护。

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::Engine;
use rand::rngs::OsRng;
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::{self, Cursor, Read, Seek, SeekFrom, Write};
use std::path::Path;
use zeroize::Zeroizing;

pub const FILE_CHUNK_SIZE: usize = 1024 * 1024;
pub const MAX_PASSWORD_BYTES: usize = 1024;
const SALT_LEN: usize = 16;
const KEY_LEN: usize = 32;
const NONCE_LEN: usize = 12;
const FILE_MAGIC: &[u8; 8] = b"MSWENC01";
const FILE_VERSION: u8 = 1;
// magic 8 + version 1 + chunk_size 4 + nonce 12 + vault UUID 36 + plaintext_len 8
pub const FILE_HEADER_LEN: usize = 69;
const ARGON2_M_COST_KIB: u32 = 19 * 1024;
const ARGON2_T_COST: u32 = 2;
const ARGON2_P_COST: u32 = 1;
const B64: base64::engine::general_purpose::GeneralPurpose =
    base64::engine::general_purpose::STANDARD;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct VaultRecord {
    pub id: String,
    pub folder_id: String,
    pub version: u32,
    pub kdf: String,
    pub m_cost_kib: u32,
    pub t_cost: u32,
    pub p_cost: u32,
    pub salt: String,
    pub wrap_nonce: String,
    pub wrapped_dek: String,
    #[serde(default = "active_state")]
    pub state: String,
}

fn active_state() -> String {
    "active".into()
}

struct FileHeader {
    plaintext_len: u64,
    chunk_size: usize,
    bytes: Vec<u8>,
}

pub fn validate_password(password: &str) -> Result<(), String> {
    if password.is_empty() {
        return Err("markdown_invalid_password: 密码不能为空".into());
    }
    if password.as_bytes().len() > MAX_PASSWORD_BYTES {
        return Err("markdown_invalid_password: 密码过长".into());
    }
    Ok(())
}

fn random_bytes<const N: usize>() -> [u8; N] {
    let mut bytes = [0u8; N];
    OsRng.fill_bytes(&mut bytes);
    bytes
}

fn derive_kek(record: &VaultRecord, password: &str) -> Result<Zeroizing<[u8; KEY_LEN]>, String> {
    validate_password(password)?;
    if record.kdf != "argon2id"
        || record.version != 1
        || !(8 * 1024..=256 * 1024).contains(&record.m_cost_kib)
        || !(1..=10).contains(&record.t_cost)
        || !(1..=4).contains(&record.p_cost)
    {
        return Err("markdown_corrupt_metadata: 不支持的密码派生参数".into());
    }
    let salt = B64
        .decode(&record.salt)
        .map_err(|_| "markdown_corrupt_metadata: 盐无效".to_string())?;
    if salt.len() != SALT_LEN {
        return Err("markdown_corrupt_metadata: 盐长度无效".into());
    }
    let params = Params::new(
        record.m_cost_kib,
        record.t_cost,
        record.p_cost,
        Some(KEY_LEN),
    )
    .map_err(|_| "markdown_corrupt_metadata: Argon2 参数无效".to_string())?;
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut kek = Zeroizing::new([0u8; KEY_LEN]);
    argon
        .hash_password_into(password.as_bytes(), &salt, &mut *kek)
        .map_err(|_| "markdown_crypto_error: 密码派生失败".to_string())?;
    Ok(kek)
}

fn wrap_aad(vault_id: &str) -> Vec<u8> {
    format!("markdown-vault-wrap-v1:{vault_id}").into_bytes()
}

pub fn create_vault(
    vault_id: String,
    folder_id: String,
    password: &str,
) -> Result<(VaultRecord, Zeroizing<[u8; KEY_LEN]>), String> {
    validate_password(password)?;
    let salt = random_bytes::<SALT_LEN>();
    let params = Params::new(
        ARGON2_M_COST_KIB,
        ARGON2_T_COST,
        ARGON2_P_COST,
        Some(KEY_LEN),
    )
    .map_err(|_| "markdown_crypto_error: Argon2 参数无效".to_string())?;
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut kek = Zeroizing::new([0u8; KEY_LEN]);
    argon
        .hash_password_into(password.as_bytes(), &salt, &mut *kek)
        .map_err(|_| "markdown_crypto_error: 密码派生失败".to_string())?;
    let mut dek = Zeroizing::new([0u8; KEY_LEN]);
    OsRng.fill_bytes(&mut *dek);
    let nonce = random_bytes::<NONCE_LEN>();
    let cipher = Aes256Gcm::new_from_slice(&*kek)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let wrapped = cipher
        .encrypt(
            Nonce::from_slice(&nonce),
            Payload {
                msg: &*dek,
                aad: &wrap_aad(&vault_id),
            },
        )
        .map_err(|_| "markdown_crypto_error: 数据密钥包装失败".to_string())?;
    let record = VaultRecord {
        id: vault_id,
        folder_id,
        version: 1,
        kdf: "argon2id".into(),
        m_cost_kib: ARGON2_M_COST_KIB,
        t_cost: ARGON2_T_COST,
        p_cost: ARGON2_P_COST,
        salt: B64.encode(salt),
        wrap_nonce: B64.encode(nonce),
        wrapped_dek: B64.encode(wrapped),
        state: "encrypting".into(),
    };
    Ok((record, dek))
}

pub fn unlock_vault(
    record: &VaultRecord,
    password: &str,
) -> Result<Zeroizing<[u8; KEY_LEN]>, String> {
    let kek = derive_kek(record, password)?;
    let nonce = B64
        .decode(&record.wrap_nonce)
        .map_err(|_| "markdown_corrupt_metadata: 包装 nonce 无效".to_string())?;
    let wrapped = B64
        .decode(&record.wrapped_dek)
        .map_err(|_| "markdown_corrupt_metadata: 包装密钥无效".to_string())?;
    if nonce.len() != NONCE_LEN || wrapped.len() != KEY_LEN + 16 {
        return Err("markdown_corrupt_metadata: 包装密钥长度无效".into());
    }
    let cipher = Aes256Gcm::new_from_slice(&*kek)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let dek = cipher
        .decrypt(
            Nonce::from_slice(&nonce),
            Payload {
                msg: &wrapped,
                aad: &wrap_aad(&record.id),
            },
        )
        .map_err(|_| "markdown_wrong_password: 密码错误或密钥记录已损坏".to_string())?;
    let mut output = Zeroizing::new([0u8; KEY_LEN]);
    output.copy_from_slice(&dek);
    Ok(output)
}

/// 加密域上传会话的临时分片密钥。每个会话独立，重启后不可恢复。
pub struct UploadCipher {
    key: Zeroizing<[u8; KEY_LEN]>,
    nonce: [u8; NONCE_LEN],
}

impl UploadCipher {
    pub fn new() -> Self {
        Self {
            key: Zeroizing::new(random_bytes::<KEY_LEN>()),
            nonce: random_bytes::<NONCE_LEN>(),
        }
    }

    fn aad(upload_id: &str, index: u64) -> Vec<u8> {
        format!("markdown-upload-part-v1:{upload_id}:{index}").into_bytes()
    }

    pub fn seal(&self, upload_id: &str, index: u64, plain: &[u8]) -> Result<Vec<u8>, String> {
        let cipher = Aes256Gcm::new_from_slice(&*self.key)
            .map_err(|_| "markdown_crypto_error: 上传密钥初始化失败".to_string())?;
        cipher
            .encrypt(
                Nonce::from_slice(&nonce_for(&self.nonce, index)),
                Payload {
                    msg: plain,
                    aad: &Self::aad(upload_id, index),
                },
            )
            .map_err(|_| "markdown_crypto_error: 上传分片加密失败".to_string())
    }

    pub fn open(&self, upload_id: &str, index: u64, sealed: &[u8]) -> Result<Vec<u8>, String> {
        let cipher = Aes256Gcm::new_from_slice(&*self.key)
            .map_err(|_| "markdown_crypto_error: 上传密钥初始化失败".to_string())?;
        cipher
            .decrypt(
                Nonce::from_slice(&nonce_for(&self.nonce, index)),
                Payload {
                    msg: sealed,
                    aad: &Self::aad(upload_id, index),
                },
            )
            .map_err(|_| {
                "markdown_upload_cipher_authentication: 临时上传分片已损坏或被篡改".to_string()
            })
    }
}

pub fn hash_bytes(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    format!("{:x}", hasher.finalize())
}

fn cipher_error(error: aes_gcm::Error) -> String {
    let _ = error;
    "markdown_cipher_authentication: 密文认证失败，文件可能被篡改或块顺序错误".into()
}

fn format_error() -> String {
    "markdown_cipher_format: 密文文件头或帧长度无效".into()
}

fn truncated_error() -> String {
    "markdown_cipher_truncated: 密文不完整".into()
}

fn read_exact<R: Read>(reader: &mut R, buffer: &mut [u8]) -> Result<(), String> {
    reader.read_exact(buffer).map_err(|error| {
        if error.kind() == io::ErrorKind::UnexpectedEof {
            truncated_error()
        } else {
            format!("markdown_storage_io: {error}")
        }
    })
}

fn write_all<W: Write>(writer: &mut W, bytes: &[u8]) -> Result<(), String> {
    writer
        .write_all(bytes)
        .map_err(|error| format!("markdown_storage_io: {error}"))
}

fn parse_header(bytes: &[u8], expected_vault: &str) -> Result<FileHeader, String> {
    if bytes.len() != FILE_HEADER_LEN || &bytes[0..8] != FILE_MAGIC {
        return Err(format_error());
    }
    if bytes[8] != FILE_VERSION {
        return Err("markdown_cipher_format: 不支持的密文版本".into());
    }
    let chunk_size = u32::from_be_bytes(bytes[9..13].try_into().unwrap()) as usize;
    if chunk_size == 0 || chunk_size > FILE_CHUNK_SIZE {
        return Err(format_error());
    }
    let vault_id = String::from_utf8(bytes[25..61].to_vec()).map_err(|_| format_error())?;
    if vault_id != expected_vault {
        return Err("markdown_cipher_vault_mismatch: 文件不属于当前加密域".into());
    }
    let plaintext_len = u64::from_be_bytes(bytes[61..69].try_into().unwrap());
    Ok(FileHeader {
        plaintext_len,
        chunk_size,
        bytes: bytes.to_vec(),
    })
}

fn encode_header(vault_id: &str, plaintext_len: u64, nonce: &[u8; NONCE_LEN]) -> Vec<u8> {
    let mut bytes = Vec::with_capacity(FILE_HEADER_LEN);
    bytes.extend_from_slice(FILE_MAGIC);
    bytes.push(FILE_VERSION);
    bytes.extend_from_slice(&(FILE_CHUNK_SIZE as u32).to_be_bytes());
    bytes.extend_from_slice(nonce);
    bytes.extend_from_slice(vault_id.as_bytes());
    bytes.extend_from_slice(&plaintext_len.to_be_bytes());
    debug_assert_eq!(bytes.len(), FILE_HEADER_LEN);
    bytes
}

fn frame_count(plaintext_len: u64, chunk_size: usize) -> u64 {
    if plaintext_len == 0 {
        1
    } else {
        plaintext_len / chunk_size as u64 + u64::from(plaintext_len % chunk_size as u64 != 0)
    }
}

fn expected_file_len(header: &FileHeader) -> u64 {
    let frames = frame_count(header.plaintext_len, header.chunk_size);
    FILE_HEADER_LEN as u64 + frames * 4 + header.plaintext_len + frames * 16
}

fn frame_aad(header: &[u8], kind: &str, object_id: &str, index: u64, last: bool) -> Vec<u8> {
    let mut aad = Vec::with_capacity(header.len() + kind.len() + object_id.len() + 10);
    aad.extend_from_slice(header);
    aad.extend_from_slice(kind.as_bytes());
    aad.push(0);
    aad.extend_from_slice(object_id.as_bytes());
    aad.push(0);
    aad.extend_from_slice(&index.to_be_bytes());
    aad.push(u8::from(last));
    aad
}

#[cfg(test)]
pub fn file_frame_size(chunk_size: usize) -> u64 {
    4 + chunk_size as u64 + 16
}

// AES-GCM nonce 只有 12 字节；直接构造拥有所有权的 GenericArray。
fn nonce_for(base: &[u8; NONCE_LEN], index: u64) -> [u8; NONCE_LEN] {
    let mut bytes = *base;
    let mut counter = [0u8; 8];
    counter.copy_from_slice(&bytes[4..12]);
    let value = u64::from_be_bytes(counter) ^ index;
    bytes[4..12].copy_from_slice(&value.to_be_bytes());
    bytes
}

pub fn encrypt_stream<R: Read, W: Write>(
    key: &[u8; KEY_LEN],
    vault_id: &str,
    kind: &str,
    object_id: &str,
    plaintext_len: u64,
    input: &mut R,
    output: &mut W,
) -> Result<(), String> {
    let nonce = random_bytes::<NONCE_LEN>();
    let header = encode_header(vault_id, plaintext_len, &nonce);
    write_all(output, &header)?;
    let cipher = Aes256Gcm::new_from_slice(key)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let mut remaining = plaintext_len;
    let mut index = 0u64;
    loop {
        let plain_len = if remaining == 0 {
            0
        } else {
            FILE_CHUNK_SIZE.min(remaining as usize)
        };
        let mut plain = vec![0u8; plain_len];
        read_exact(input, &mut plain)?;
        remaining -= plain_len as u64;
        let last = remaining == 0;
        let aad = frame_aad(&header, kind, object_id, index, last);
        let sealed = cipher
            .encrypt(
                Nonce::from_slice(&nonce_for(&nonce, index)),
                Payload {
                    msg: &plain,
                    aad: &aad,
                },
            )
            .map_err(|_| "markdown_crypto_error: 加密失败".to_string())?;
        write_all(output, &(sealed.len() as u32).to_be_bytes())?;
        write_all(output, &sealed)?;
        index += 1;
        if last {
            break;
        }
    }
    output
        .flush()
        .map_err(|error| format!("markdown_storage_io: {error}"))
}

fn read_header_from<R: Read + Seek>(
    input: &mut R,
    expected_vault: &str,
) -> Result<FileHeader, String> {
    input
        .seek(SeekFrom::Start(0))
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    let mut bytes = [0u8; FILE_HEADER_LEN];
    read_exact(input, &mut bytes)?;
    parse_header(&bytes, expected_vault)
}

fn read_frame<R: Read>(
    input: &mut R,
    cipher: &Aes256Gcm,
    header: &FileHeader,
    kind: &str,
    object_id: &str,
    index: u64,
) -> Result<(Vec<u8>, bool), String> {
    let frames = frame_count(header.plaintext_len, header.chunk_size);
    if index >= frames {
        return Err("markdown_invalid_offset: 密文块序号越界".into());
    }
    let length_offset = FILE_HEADER_LEN as u64 + index * (4 + FILE_CHUNK_SIZE as u64 + 16);
    // 调用方通常已定位；此偏移仅用于校验，实际 seek 由专用函数完成。
    let _ = length_offset;
    let mut length_bytes = [0u8; 4];
    read_exact(input, &mut length_bytes)?;
    let sealed_len = u32::from_be_bytes(length_bytes) as usize;
    let expected_plain_len = expected_frame_plain_len(header, index);
    if sealed_len != expected_plain_len + 16 || sealed_len > FILE_CHUNK_SIZE + 16 {
        return Err(truncated_error());
    }
    let mut sealed = vec![0u8; sealed_len];
    read_exact(input, &mut sealed)?;
    let last = index + 1 == frames;
    let aad = frame_aad(&header.bytes, kind, object_id, index, last);
    let plain = cipher
        .decrypt(
            Nonce::from_slice(&nonce_for(&header.bytes[13..25].try_into().unwrap(), index)),
            Payload {
                msg: &sealed,
                aad: &aad,
            },
        )
        .map_err(cipher_error)?;
    if plain.len() != expected_plain_len {
        return Err(format_error());
    }
    Ok((plain, last))
}

fn expected_frame_plain_len(header: &FileHeader, index: u64) -> usize {
    if header.plaintext_len == 0 {
        return 0;
    }
    let start = index * header.chunk_size as u64;
    let remaining = header.plaintext_len.saturating_sub(start);
    header.chunk_size.min(remaining as usize)
}

pub fn decrypt_stream<R: Read + Seek, W: Write>(
    key: &[u8; KEY_LEN],
    expected_vault: &str,
    kind: &str,
    object_id: &str,
    input: &mut R,
    output: &mut W,
) -> Result<u64, String> {
    let header = read_header_from(input, expected_vault)?;
    let expected_len = expected_file_len(&header);
    let actual_len = input
        .seek(SeekFrom::End(0))
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    input
        .seek(SeekFrom::Start(FILE_HEADER_LEN as u64))
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    if actual_len != expected_len {
        return Err(truncated_error());
    }
    let cipher = Aes256Gcm::new_from_slice(key)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let frames = frame_count(header.plaintext_len, header.chunk_size);
    let mut total = 0u64;
    for index in 0..frames {
        let (plain, last) = read_frame(input, &cipher, &header, kind, object_id, index)?;
        total += plain.len() as u64;
        write_all(output, &plain)?;
        if last != (index + 1 == frames) {
            return Err(format_error());
        }
    }
    let mut extra = [0u8; 1];
    match input.read(&mut extra) {
        Ok(0) => {}
        Ok(_) => return Err(truncated_error()),
        Err(error) => return Err(format!("markdown_storage_io: {error}")),
    }
    if total != header.plaintext_len {
        return Err(format_error());
    }
    output
        .flush()
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    Ok(total)
}

/// 读取未认证信封中声明的正文长度，仅用于判断保存崩溃窗口；
/// 不能据此信任内容，真正恢复备份时仍逐帧认证。
pub fn declared_plaintext_len(bytes: &[u8], expected_vault: &str) -> Option<u64> {
    let mut input = Cursor::new(bytes);
    read_header_from(&mut input, expected_vault)
        .ok()
        .map(|header| header.plaintext_len)
}

pub fn decrypt_bytes(
    key: &[u8; KEY_LEN],
    expected_vault: &str,
    kind: &str,
    object_id: &str,
    bytes: &[u8],
) -> Result<Vec<u8>, String> {
    let mut input = Cursor::new(bytes);
    let mut output = Vec::new();
    // Cursor 的 metadata() 不可用；先做精确长度检查，再用不依赖 metadata 的读取。
    let header = read_header_from(&mut input, expected_vault)?;
    if bytes.len() as u64 != expected_file_len(&header) {
        return Err(truncated_error());
    }
    decrypt_after_header(key, kind, object_id, &header, &mut input, &mut output)?;
    Ok(output)
}

fn decrypt_after_header<R: Read>(
    key: &[u8; KEY_LEN],
    kind: &str,
    object_id: &str,
    header: &FileHeader,
    input: &mut R,
    output: &mut Vec<u8>,
) -> Result<(), String> {
    let cipher = Aes256Gcm::new_from_slice(key)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let frames = frame_count(header.plaintext_len, header.chunk_size);
    let mut total = 0u64;
    for index in 0..frames {
        let (plain, _) = read_frame(input, &cipher, header, kind, object_id, index)?;
        total += plain.len() as u64;
        output.extend_from_slice(&plain);
    }
    if total != header.plaintext_len {
        return Err(format_error());
    }
    Ok(())
}

/// 在两个对象绑定之间逐帧重加密。每帧解密后立即加密并写出，
/// 不在内存中保留整个附件，也不产生明文中间文件。
#[allow(clippy::too_many_arguments)]
pub fn reencrypt_stream<R: Read + Seek, W: Write>(
    source_key: &[u8; KEY_LEN],
    source_vault: &str,
    source_object: &str,
    target_key: &[u8; KEY_LEN],
    target_vault: &str,
    target_object: &str,
    input: &mut R,
    output: &mut W,
) -> Result<(), String> {
    let source_header = read_header_from(input, source_vault)?;
    let actual_len = input
        .seek(SeekFrom::End(0))
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    input
        .seek(SeekFrom::Start(FILE_HEADER_LEN as u64))
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    if actual_len != expected_file_len(&source_header) {
        return Err(truncated_error());
    }
    let source_cipher = Aes256Gcm::new_from_slice(source_key)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let target_cipher = Aes256Gcm::new_from_slice(target_key)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    let nonce = random_bytes::<NONCE_LEN>();
    let target_header = encode_header(target_vault, source_header.plaintext_len, &nonce);
    write_all(output, &target_header)?;
    let frames = frame_count(source_header.plaintext_len, source_header.chunk_size);
    for index in 0..frames {
        let (plain, last) = read_frame(
            input,
            &source_cipher,
            &source_header,
            "asset",
            source_object,
            index,
        )?;
        let aad = frame_aad(&target_header, "asset", target_object, index, last);
        let sealed = target_cipher
            .encrypt(
                Nonce::from_slice(&nonce_for(&nonce, index)),
                Payload {
                    msg: &plain,
                    aad: &aad,
                },
            )
            .map_err(|_| "markdown_crypto_error: 加密失败".to_string())?;
        write_all(output, &(sealed.len() as u32).to_be_bytes())?;
        write_all(output, &sealed)?;
    }
    output
        .flush()
        .map_err(|error| format!("markdown_storage_io: {error}"))
}

pub fn encrypt_bytes(
    key: &[u8; KEY_LEN],
    vault_id: &str,
    kind: &str,
    object_id: &str,
    plaintext: &[u8],
) -> Result<Vec<u8>, String> {
    let mut input = Cursor::new(plaintext);
    let mut output = Vec::new();
    encrypt_stream(
        key,
        vault_id,
        kind,
        object_id,
        plaintext.len() as u64,
        &mut input,
        &mut output,
    )?;
    Ok(output)
}

pub fn is_encrypted_bytes(bytes: &[u8]) -> bool {
    bytes.len() >= 8 && &bytes[0..8] == FILE_MAGIC
}

pub fn is_encrypted_file(path: &Path) -> Result<bool, String> {
    let mut file = File::open(path).map_err(|error| format!("markdown_storage_io: {error}"))?;
    let mut magic = [0u8; 8];
    match file.read_exact(&mut magic) {
        Ok(()) => Ok(&magic == FILE_MAGIC),
        Err(error) if error.kind() == io::ErrorKind::UnexpectedEof => Ok(false),
        Err(error) => Err(format!("markdown_storage_io: {error}")),
    }
}

pub fn plaintext_len(path: &Path, expected_vault: &str) -> Result<u64, String> {
    let mut file = File::open(path).map_err(|error| format!("markdown_storage_io: {error}"))?;
    let header = read_header_from(&mut file, expected_vault)?;
    let actual = file
        .metadata()
        .map_err(|error| format!("markdown_storage_io: {error}"))?
        .len();
    if actual != expected_file_len(&header) {
        return Err(truncated_error());
    }
    Ok(header.plaintext_len)
}

pub fn verify_file(
    key: &[u8; KEY_LEN],
    expected_vault: &str,
    kind: &str,
    object_id: &str,
    path: &Path,
) -> Result<(), String> {
    let mut input = File::open(path).map_err(|error| format!("markdown_storage_io: {error}"))?;
    let mut sink = io::sink();
    decrypt_stream(key, expected_vault, kind, object_id, &mut input, &mut sink)?;
    Ok(())
}

/// 下载会话按顺序读取一帧；偏移必须落在分块边界。
pub fn read_frame_at(
    key: &[u8; KEY_LEN],
    expected_vault: &str,
    kind: &str,
    object_id: &str,
    path: &Path,
    index: u64,
) -> Result<(Vec<u8>, bool), String> {
    let mut input = File::open(path).map_err(|error| format!("markdown_storage_io: {error}"))?;
    let header = read_header_from(&mut input, expected_vault)?;
    let actual = input
        .metadata()
        .map_err(|error| format!("markdown_storage_io: {error}"))?
        .len();
    if actual != expected_file_len(&header) {
        return Err(truncated_error());
    }
    let frames = frame_count(header.plaintext_len, header.chunk_size);
    if index >= frames {
        return Err("markdown_invalid_offset: 下载块序号越界".into());
    }
    let offset = FILE_HEADER_LEN as u64 + index * (4 + header.chunk_size as u64 + 16);
    input
        .seek(SeekFrom::Start(offset))
        .map_err(|error| format!("markdown_storage_io: {error}"))?;
    let cipher = Aes256Gcm::new_from_slice(key)
        .map_err(|_| "markdown_crypto_error: 密钥初始化失败".to_string())?;
    read_frame(&mut input, &cipher, &header, kind, object_id, index)
}

#[cfg(test)]
mod crypto_tests {
    use super::*;

    #[test]
    fn envelope_rejects_tamper_and_wrong_object_binding() {
        let key = [9u8; 32];
        let vault = uuid::Uuid::new_v4().to_string();
        let plain = b"hello markdown";
        let encrypted = encrypt_bytes(&key, &vault, "document", "doc", plain).unwrap();
        assert_eq!(
            decrypt_bytes(&key, &vault, "document", "doc", &encrypted).unwrap(),
            plain
        );
        assert!(decrypt_bytes(&key, &vault, "document", "other", &encrypted).is_err());
        let mut tampered = encrypted;
        let last = tampered.len() - 1;
        tampered[last] ^= 1;
        assert!(decrypt_bytes(&key, &vault, "document", "doc", &tampered).is_err());
    }
}

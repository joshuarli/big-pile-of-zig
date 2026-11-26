// Differential oracle for BPOZ-11. Reads the qualification protocol and
// reports what the pinned graviola commit computes. Never shipped.
use graviola::aead::{AesGcm, ChaCha20Poly1305};
use graviola::hashing::{Hash, HashContext, Sha256, Sha384, Sha512};
use graviola::hashing::hmac::Hmac;
use graviola::key_agreement::{mlkem768, p256, p384, x25519};
use graviola::signing::ecdsa::{P256, P384, VerifyingKey};
use graviola::signing::eddsa::Ed25519VerifyingKey;
use std::hint::black_box;
use std::io::{self, Write};
use std::time::Instant;

const REJECT: &str = "reject";
const ACCEPT: &str = "accept";

fn unhex(value: &str) -> Result<Vec<u8>, ()> {
    if value == "-" { return Ok(Vec::new()); }
    if value.len() % 2 != 0 { return Err(()); }
    let mut out = Vec::with_capacity(value.len() / 2);
    let bytes = value.as_bytes();
    for pair in bytes.chunks_exact(2) {
        let hi = (pair[0] as char).to_digit(16).ok_or(())?;
        let lo = (pair[1] as char).to_digit(16).ok_or(())?;
        out.push(((hi << 4) | lo) as u8);
    }
    Ok(out)
}

fn hex(bytes: &[u8]) -> String {
    if bytes.is_empty() { return "-".to_string(); }
    const A: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &byte in bytes {
        out.push(A[(byte >> 4) as usize] as char);
        out.push(A[(byte & 15) as usize] as char);
    }
    out
}

fn hkdf<H: Hash>(ikm: &[u8], salt: &[u8], info: &[u8], len: usize) -> Result<String, ()> {
    let mut prk = Hmac::<H>::new(salt);
    prk.update(ikm);
    let prk = prk.finish();
    let mut out = Vec::new();
    let mut counter = 1u8;
    let mut previous: Vec<u8> = Vec::new();
    while out.len() < len {
        let mut block = Hmac::<H>::new(prk.as_ref());
        block.update(&previous);
        block.update(info);
        block.update(&[counter]);
        previous = block.finish().as_ref().to_vec();
        out.extend_from_slice(&previous);
        counter = counter.checked_add(1).ok_or(())?;
    }
    out.truncate(len);
    Ok(hex(&out))
}

fn compute(fields: &[&str]) -> String {
    let op = fields[0];
    let result = (|| -> Result<String, ()> {
        match op {
            "x25519" => {
                let secret = unhex(fields[1])?;
                let peer = unhex(fields[2])?;
                let secret: [u8; 32] = secret.try_into().map_err(|_| ())?;
                let peer: [u8; 32] = peer.try_into().map_err(|_| ())?;
                let ours = x25519::StaticPrivateKey::try_from_slice(&secret).map_err(|_| ())?;
                let theirs = x25519::PublicKey::from_array(&peer);
                let shared = ours.diffie_hellman(&theirs).map_err(|_| ())?;
                Ok(hex(&shared.0))
            }
            "p256" => {
                let secret = unhex(fields[1])?;
                let peer = unhex(fields[2])?;
                let ours = p256::StaticPrivateKey::from_bytes(&secret).map_err(|_| ())?;
                let theirs = p256::PublicKey::from_x962_uncompressed(&peer).map_err(|_| ())?;
                let shared = ours.diffie_hellman(&theirs).map_err(|_| ())?;
                Ok(hex(&shared.0))
            }
            "p384" => {
                let secret = unhex(fields[1])?;
                let peer = unhex(fields[2])?;
                let ours = p384::StaticPrivateKey::from_bytes(&secret).map_err(|_| ())?;
                let theirs = p384::PublicKey::from_x962_uncompressed(&peer).map_err(|_| ())?;
                let shared = ours.diffie_hellman(&theirs).map_err(|_| ())?;
                Ok(hex(&shared.0))
            }
            "ecdsa_p256" => {
                let public = unhex(fields[1])?;
                let msg = unhex(fields[2])?;
                let sig = unhex(fields[3])?;
                let key = VerifyingKey::<P256>::from_x962_uncompressed(&public).map_err(|_| ())?;
                key.verify_asn1::<Sha256>(&[&msg], &sig).map_err(|_| ())?;
                Ok(ACCEPT.to_string())
            }
            "ecdsa_p384" => {
                let public = unhex(fields[1])?;
                let msg = unhex(fields[2])?;
                let sig = unhex(fields[3])?;
                let key = VerifyingKey::<P384>::from_x962_uncompressed(&public).map_err(|_| ())?;
                key.verify_asn1::<Sha384>(&[&msg], &sig).map_err(|_| ())?;
                Ok(ACCEPT.to_string())
            }
            "ed25519" => {
                let public = unhex(fields[1])?;
                let msg = unhex(fields[2])?;
                let sig = unhex(fields[3])?;
                let key = Ed25519VerifyingKey::from_bytes(&public).map_err(|_| ())?;
                key.verify(&sig, &msg).map_err(|_| ())?;
                Ok(ACCEPT.to_string())
            }
            "aes128_gcm" | "aes256_gcm" | "chacha20_poly1305" => {
                let key = unhex(fields[1])?;
                let nonce = unhex(fields[2])?;
                let aad = unhex(fields[3])?;
                let mut ct = unhex(fields[4])?;
                let tag = unhex(fields[5])?;
                let nonce: [u8; 12] = nonce.try_into().map_err(|_| ())?;
                if op == "chacha20_poly1305" {
                    let key: [u8; 32] = key.try_into().map_err(|_| ())?;
                    ChaCha20Poly1305::new(key).decrypt(&nonce, &aad, &mut ct, &tag).map_err(|_| ())?;
                } else {
                    AesGcm::new(&key).decrypt(&nonce, &aad, &mut ct, &tag).map_err(|_| ())?;
                }
                Ok(hex(&ct))
            }
            "hkdf256" => hkdf::<Sha256>(&unhex(fields[1])?, &unhex(fields[2])?, &unhex(fields[3])?, fields[4].parse().map_err(|_| ())?),
            "hkdf512" => hkdf::<Sha512>(&unhex(fields[1])?, &unhex(fields[2])?, &unhex(fields[3])?, fields[4].parse().map_err(|_| ())?),
            "sha256" => {
                let mut h = Sha256::new();
                h.update(&unhex(fields[1])?);
                Ok(hex(h.finish().as_ref()))
            }
            "sha384" => {
                let mut h = Sha384::new();
                h.update(&unhex(fields[1])?);
                Ok(hex(h.finish().as_ref()))
            }
            "sha512" => {
                let mut h = Sha512::new();
                h.update(&unhex(fields[1])?);
                Ok(hex(h.finish().as_ref()))
            }
            "mlkem_keygen" => {
                let seed = unhex(fields[1])?;
                let seed: [u8; 64] = seed.try_into().map_err(|_| ())?;
                let dk = mlkem768::DecapKey::keygen_internal(&seed);
                Ok(format!("{}{}", hex(&dk.encapsulation_key().as_bytes()), hex(&dk.as_bytes())))
            }
            _ => Err(()),
        }
    })();
    result.unwrap_or_else(|_| REJECT.to_string())
}

fn bench(name: &str, iterations: usize) {
    let mut seed = [0u8; 32];
    graviola::random::fill(&mut seed).unwrap();
    let plain = [0x5au8; 16];
    let before = Instant::now();
    for _ in 0..iterations {
        match name {
            "sha256" => {
                let mut h = Sha256::new();
                h.update(black_box(&plain));
                black_box(h.finish());
            }
            "aes256_gcm_16b" => {
                let key = graviola::aead::AesGcm::new(black_box(&seed));
                let mut ct = plain;
                let mut tag = [0u8; 16];
                key.encrypt(black_box(&[0u8; 12]), &[], &mut ct, &mut tag);
                black_box(tag);
            }
            "chacha20_poly1305_16b" => {
                let key = ChaCha20Poly1305::new(black_box(seed));
                let mut ct = plain;
                let mut tag = [0u8; 16];
                key.encrypt(black_box(&[0u8; 12]), &[], &mut ct, &mut tag);
                black_box(tag);
            }
            "x25519" => {
                let ours = x25519::PrivateKey::new_random().unwrap();
                black_box(ours.public_key());
                let theirs = x25519::PrivateKey::new_random().unwrap();
                black_box(ours.diffie_hellman(&theirs.public_key()).unwrap());
            }
            "ed25519_sign" => {
                let key = graviola::signing::eddsa::Ed25519SigningKey::from_bytes(&seed).unwrap();
                black_box(key.sign(black_box(b"qualification")));
            }
            "mlkem768_keygen" => {
                let dk = mlkem768::DecapKey::generate().unwrap();
                black_box(dk.encapsulation_key().as_bytes());
            }
            "mlkem768_encaps" => {
                let dk = mlkem768::DecapKey::generate().unwrap();
                black_box(dk.encapsulation_key().encaps().unwrap());
            }
            "tls13-handshake" => {
                // graviola is a primitive oracle: it has no TLS stack. There
                // is no comparable handshake row, so the lane reports a skip.
                println!("qualification: bench graviola tls13-handshake SKIP no TLS implementation in oracle");
                return;
            }
            _ => {
                println!("qualification: bench graviola unknown operation");
                return;
            }
        }
    }
    let ns = before.elapsed().as_nanos();
    println!(
        "qualification: bench graviola {} iterations={} total_ns={} ns_per_op={:.1}",
        name,
        iterations,
        ns,
        ns as f64 / iterations as f64
    );
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 4 && args[1] == "bench" {
        bench(&args[2], args[3].parse().unwrap());
        return;
    }
    if args.len() >= 3 && args[1] == "differential" {
        let input = std::fs::read_to_string(&args[2]).expect("read protocol");
        let stdout = io::stdout();
        let mut out = io::BufWriter::new(stdout.lock());
        for (index, line) in input.lines().enumerate() {
            if line.is_empty() || line.starts_with('#') { continue; }
            let fields: Vec<&str> = line.split_whitespace().collect();
            writeln!(out, "{} {}", index + 1, compute(&fields)).unwrap();
        }
        out.flush().unwrap();
        return;
    }
    panic!("usage: oracle differential <protocol> | oracle bench <name> <iterations>");
}

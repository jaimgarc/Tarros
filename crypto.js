// End-to-end encryption helpers (browser Web Crypto API).
// The shared passphrase never leaves the phone; the server only stores ciphertext.
(function (root) {
  const SALT = "tarros-de-notas-v1";   // fixed salt: both phones must derive the same key
  const ITERATIONS = 250000;
  const CHECK_TEXT = "tarros-ok";

  const enc = new TextEncoder();
  const dec = new TextDecoder();
  const subtle = (root.crypto || require("crypto").webcrypto).subtle;
  const getRandom = (n) => (root.crypto || require("crypto").webcrypto).getRandomValues(new Uint8Array(n));

  function toB64(bytes) {
    let s = "";
    for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s);
  }
  function fromB64(b64) {
    const s = atob(b64);
    const out = new Uint8Array(s.length);
    for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
    return out;
  }

  // passphrase -> AES-GCM key. Returned as base64 raw key so it can be kept on the device.
  async function deriveKeyB64(passphrase) {
    const base = await subtle.importKey("raw", enc.encode(passphrase), "PBKDF2", false, ["deriveBits"]);
    const bits = await subtle.deriveBits(
      { name: "PBKDF2", salt: enc.encode(SALT), iterations: ITERATIONS, hash: "SHA-256" },
      base, 256
    );
    return toB64(new Uint8Array(bits));
  }

  async function importKey(keyB64) {
    return subtle.importKey("raw", fromB64(keyB64), "AES-GCM", false, ["encrypt", "decrypt"]);
  }

  // text -> base64( iv(12) + ciphertext )
  async function encrypt(key, text) {
    const iv = getRandom(12);
    const ct = new Uint8Array(await subtle.encrypt({ name: "AES-GCM", iv }, key, enc.encode(text)));
    const out = new Uint8Array(iv.length + ct.length);
    out.set(iv, 0);
    out.set(ct, iv.length);
    return toB64(out);
  }

  // base64 -> text. Throws if the key is wrong or the data was tampered with.
  async function decrypt(key, b64) {
    const data = fromB64(b64);
    const iv = data.slice(0, 12);
    const ct = data.slice(12);
    const pt = await subtle.decrypt({ name: "AES-GCM", iv }, key, ct);
    return dec.decode(pt);
  }

  const api = { deriveKeyB64, importKey, encrypt, decrypt, CHECK_TEXT };
  root.NotesCrypto = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof self !== "undefined" ? self : globalThis);

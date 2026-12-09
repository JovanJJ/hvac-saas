import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";

function envelopeKey() {
  const key = process.env.INVITATION_MAIL_ENVELOPE_KEY ?? "";
  if (!/^[a-f0-9]{64}$/i.test(key)) throw new Error("invalid_mail_envelope_key");
  return Buffer.from(key, "hex");
}

export function sealInvitation(token: string, scope: string) {
  const nonce = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", envelopeKey(), nonce);
  cipher.setAAD(Buffer.from(scope));
  const ciphertext = Buffer.concat([cipher.update(token, "utf8"), cipher.final()]);
  return Buffer.concat([nonce, cipher.getAuthTag(), ciphertext]).toString("base64url");
}

export function openInvitation(envelope: string, scope: string) {
  const payload = Buffer.from(envelope, "base64url");
  const decipher = createDecipheriv("aes-256-gcm", envelopeKey(), payload.subarray(0, 12));
  decipher.setAAD(Buffer.from(scope));
  decipher.setAuthTag(payload.subarray(12, 28));
  return Buffer.concat([decipher.update(payload.subarray(28)), decipher.final()]).toString("utf8");
}

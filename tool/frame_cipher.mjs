import {createCipheriv, createDecipheriv} from 'node:crypto';

// Fixed F13 wire-format parameters; independent of accounts and frame identity.
const frameKey = Buffer.from('1234567890abcdef1122334455667788a1b2c3d4e5f60112233445566778899a', 'hex');
const frameIv = Buffer.from('112233445566778899aabbccddeeff00', 'hex');

export function makeCipher(key, iv) {
  return {
    encrypt(value) {
      const cipher = createCipheriv('aes-256-cbc', key, iv);
      return Buffer.concat([cipher.update(JSON.stringify(value)), cipher.final()]).toString('base64');
    },
    decrypt(text) {
      const cipher = createDecipheriv('aes-256-cbc', key, iv);
      return Buffer.concat([cipher.update(Buffer.from(text.trim(), 'base64')), cipher.final()]).toString('utf8');
    },
  };
}

export function createFrameCipher() {
  return makeCipher(frameKey, frameIv);
}

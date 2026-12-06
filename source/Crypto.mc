import Toybox.Lang;
import Toybox.Cryptography;

module Crypto {

    function sha1(data as ByteArray) as ByteArray {
        var h = new Cryptography.Hash({:algorithm => Cryptography.HASH_SHA1});
        h.update(data);
        return h.digest();
    }

    function sha256(data as ByteArray) as ByteArray {
        var h = new Cryptography.Hash({:algorithm => Cryptography.HASH_SHA256});
        h.update(data);
        return h.digest();
    }

    function hmacSha256(key as ByteArray, data as ByteArray) as ByteArray {
        var h = new Cryptography.HashBasedMessageAuthenticationCode({
            :algorithm => Cryptography.HASH_SHA256,
            :key => key
        });
        h.update(data);
        return h.digest();
    }

    function randomBytes(count as Number) as ByteArray {
        return Cryptography.randomBytes(count);
    }

    // AES-128-GCM with 12-byte nonces and 16-byte tags (NIST SP 800-38D).
    // Connect IQ only exposes raw AES (ECB/CBC), so CTR mode and GHASH are
    // built here on top of the device's AES block function.
    class AesGcm {
        private var _cipher as Cryptography.Cipher;
        private var _h as Array<Number>;

        function initialize(key as ByteArray) {
            _cipher = new Cryptography.Cipher({
                :algorithm => Cryptography.CIPHER_AES128,
                :mode => Cryptography.MODE_ECB,
                :key => key
            });
            _h = toWords(_cipher.encrypt(new [16]b));
        }

        // Returns [ciphertext, tag].
        function encrypt(nonce as ByteArray, plaintext as ByteArray, aad as ByteArray) as Array<ByteArray> {
            var ciphertext = ctr(nonce, plaintext);
            return [ciphertext, computeTag(nonce, aad, ciphertext)];
        }

        // Returns the plaintext, or null when authentication fails.
        function decrypt(nonce as ByteArray, ciphertext as ByteArray, aad as ByteArray, tag as ByteArray) as ByteArray or Null {
            if (nonce.size() != 12 || tag.size() != 16) {
                return null;
            }
            if (!Bytes.equal(computeTag(nonce, aad, ciphertext), tag)) {
                return null;
            }
            return ctr(nonce, ciphertext);
        }

        private function counterBlock(nonce as ByteArray, counter as Number) as ByteArray {
            return Bytes.concat([nonce, Bytes.u32be(counter)]);
        }

        private function ctr(nonce as ByteArray, input as ByteArray) as ByteArray {
            var out = new [input.size()]b;
            var counter = 2;
            for (var offset = 0; offset < input.size(); offset += 16) {
                var keystream = _cipher.encrypt(counterBlock(nonce, counter));
                counter++;
                for (var i = 0; i < 16 && offset + i < input.size(); i++) {
                    out[offset + i] = input[offset + i] ^ keystream[i];
                }
            }
            return out;
        }

        private function computeTag(nonce as ByteArray, aad as ByteArray, ciphertext as ByteArray) as ByteArray {
            var y = [0, 0, 0, 0];
            y = ghashBlocks(y, aad);
            y = ghashBlocks(y, ciphertext);
            var lengths = Bytes.concat([
                Bytes.u32be(0), Bytes.u32be(aad.size() * 8),
                Bytes.u32be(0), Bytes.u32be(ciphertext.size() * 8)
            ]);
            y = ghashBlock(y, toWords(lengths));
            var s = fromWords(y);
            return Bytes.xor(_cipher.encrypt(counterBlock(nonce, 1)), s);
        }

        private function ghashBlocks(y as Array<Number>, data as ByteArray) as Array<Number> {
            for (var offset = 0; offset < data.size(); offset += 16) {
                var block = new [16]b;
                for (var i = 0; i < 16 && offset + i < data.size(); i++) {
                    block[i] = data[offset + i];
                }
                y = ghashBlock(y, toWords(block));
            }
            return y;
        }

        private function ghashBlock(y as Array<Number>, x as Array<Number>) as Array<Number> {
            return gfMul([y[0] ^ x[0], y[1] ^ x[1], y[2] ^ x[2], y[3] ^ x[3]], _h);
        }

        // Multiplication in GF(2^128) using GCM's reflected bit order.
        private function gfMul(x as Array<Number>, v as Array<Number>) as Array<Number> {
            var z0 = 0, z1 = 0, z2 = 0, z3 = 0;
            var v0 = v[0], v1 = v[1], v2 = v[2], v3 = v[3];
            for (var i = 0; i < 128; i++) {
                if (((x[i >> 5] >> (31 - (i & 31))) & 1) == 1) {
                    z0 ^= v0;
                    z1 ^= v1;
                    z2 ^= v2;
                    z3 ^= v3;
                }
                var lsb = v3 & 1;
                v3 = ((v3 >> 1) & 0x7FFFFFFF) | ((v2 & 1) << 31);
                v2 = ((v2 >> 1) & 0x7FFFFFFF) | ((v1 & 1) << 31);
                v1 = ((v1 >> 1) & 0x7FFFFFFF) | ((v0 & 1) << 31);
                v0 = (v0 >> 1) & 0x7FFFFFFF;
                if (lsb == 1) {
                    v0 ^= -0x1F000000; // 0xE1000000, the GCM reduction polynomial
                }
            }
            return [z0, z1, z2, z3];
        }

        private function toWords(block as ByteArray) as Array<Number> {
            var words = new [4] as Array<Number>;
            for (var w = 0; w < 4; w++) {
                var o = w * 4;
                words[w] = (block[o] << 24) | (block[o + 1] << 16) | (block[o + 2] << 8) | block[o + 3];
            }
            return words;
        }

        private function fromWords(words as Array<Number>) as ByteArray {
            return Bytes.concat([Bytes.u32be(words[0]), Bytes.u32be(words[1]), Bytes.u32be(words[2]), Bytes.u32be(words[3])]);
        }
    }
}

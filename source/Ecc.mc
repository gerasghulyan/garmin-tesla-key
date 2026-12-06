import Toybox.Lang;
import Toybox.Cryptography;

// NIST P-256 ECDH on top of Toybox.Cryptography.
//
// Connect IQ documents its key bytes as "little-endian" without specifying the
// exact layout, and the layout has differed from what developers expected (see
// the Connect IQ forum report "cryptography module not behaving as expected").
// Instead of hard-coding a guess, calibrate() runs Tesla's published ECDH test
// vector once and records which byte layout this device uses.
module Ecc {

    // Test keys and expected shared key from Tesla's protocol specification
    // (vehicle-command/pkg/protocol/protocol.md). Never enrolled in a vehicle.
    const TEST_CLIENT_PRIVATE = "2538cdc29a97c19c1e99a637d6cf4f8c970c118b56ede1e6323e6d162c4b30db";
    const TEST_CLIENT_PUBLIC = "04b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e";
    const TEST_VEHICLE_PUBLIC = "04c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d97";
    const TEST_SHARED_KEY = "1b2fce19967b79db696f909cff89ea9a";

    const PUBLIC_LAYOUT_COUNT = 6;
    const SECRET_MODE_COUNT = 6;

    // Converts an uncompressed SEC1 point (0x04 || X || Y, big-endian) into the
    // given device layout.
    function toDevicePublic(point as ByteArray, layout as Number) as ByteArray {
        var x = point.slice(1, 33);
        var y = point.slice(33, 65);
        switch (layout) {
            case 0: return Bytes.concat([Bytes.reverse(x), Bytes.reverse(y)]);
            case 1: return Bytes.reverse(point.slice(1, 65));
            case 2: return point.slice(1, 65);
            case 3: return point;
            case 4: return Bytes.reverse(point);
            default: return Bytes.concat([Bytes.reverse(y), Bytes.reverse(x)]);
        }
    }

    function fromDevicePublic(raw as ByteArray, layout as Number) as ByteArray {
        var prefix = [0x04]b;
        switch (layout) {
            case 0: return Bytes.concat([prefix, Bytes.reverse(raw.slice(0, 32)), Bytes.reverse(raw.slice(32, 64))]);
            case 1: return Bytes.concat([prefix, Bytes.reverse(raw)]);
            case 2: return Bytes.concat([prefix, raw]);
            case 3: return raw;
            case 4: return Bytes.reverse(raw);
            default: return Bytes.concat([prefix, Bytes.reverse(raw.slice(32, 64)), Bytes.reverse(raw.slice(0, 32))]);
        }
    }

    // Extracts the big-endian 32-byte X coordinate of the ECDH shared point.
    function sharedX(secret as ByteArray, mode as Number) as ByteArray or Null {
        var n = secret.size();
        switch (mode) {
            case 0: return n == 32 ? secret : null;
            case 1: return n == 32 ? Bytes.reverse(secret) : null;
            case 2: return n >= 64 ? secret.slice(n - 64, n - 32) : null;
            case 3: return n >= 64 ? Bytes.reverse(secret.slice(0, 32)) : null;
            case 4: return n >= 64 ? Bytes.reverse(secret.slice(32, 64)) : null;
            default: return n == 65 ? secret.slice(1, 33) : null;
        }
    }

    function privateFromBigEndian(scalar as ByteArray, order as Number) as ByteArray {
        return order == 0 ? Bytes.reverse(scalar) : scalar;
    }

    // Returns {"layout" => n, "secret" => n} or null if no combination reproduces
    // Tesla's test vector (meaning this device's ECDH is unusable).
    function calibrate() as Dictionary or Null {
        var expectedPublic = Bytes.fromHex(TEST_CLIENT_PUBLIC);
        var expectedKey = Bytes.fromHex(TEST_SHARED_KEY);
        var vehicle = Bytes.fromHex(TEST_VEHICLE_PUBLIC);
        var scalar = Bytes.fromHex(TEST_CLIENT_PRIVATE);

        for (var order = 0; order < 2; order++) {
            var keyPair = null;
            try {
                keyPair = new Cryptography.KeyPair({
                    :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1,
                    :privateKey => privateFromBigEndian(scalar, order)
                });
            } catch (e) {
                continue;
            }
            var raw = keyPair.getPublicKey().getBytes();
            if (raw == null) {
                continue;
            }
            for (var layout = 0; layout < PUBLIC_LAYOUT_COUNT; layout++) {
                if (!Bytes.equal(fromDevicePublic(raw, layout), expectedPublic)) {
                    continue;
                }
                var secret = rawSecret(keyPair.getPrivateKey(), vehicle, layout);
                if (secret == null) {
                    continue;
                }
                for (var mode = 0; mode < SECRET_MODE_COUNT; mode++) {
                    var x = sharedX(secret, mode);
                    if (x != null && Bytes.equal(sessionKey(x), expectedKey)) {
                        return {"layout" => layout, "secret" => mode};
                    }
                }
            }
        }
        return null;
    }

    function rawSecret(privateKey as Cryptography.Key, peerPoint as ByteArray, layout as Number) as ByteArray or Null {
        try {
            // The SDK declares this parameter as HashAlgorithm, but documents
            // and expects a KEY_PAIR_* constant.
            var peer = Cryptography.createPublicKey(
                Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1 as Cryptography.HashAlgorithm,
                toDevicePublic(peerPoint, layout));
            var agreement = new Cryptography.KeyAgreement({
                :protocol => Cryptography.KEY_AGREEMENT_ECDH,
                :privateKey => privateKey
            });
            agreement.addKey(peer);
            return agreement.generateSecret();
        } catch (e) {
            return null;
        }
    }

    // K = SHA1(BIG_ENDIAN(Sx, 32))[:16]
    function sessionKey(sharedXBigEndian as ByteArray) as ByteArray {
        return Crypto.sha1(sharedXBigEndian).slice(0, 16);
    }

    // Generates the watch's key pair. Returns {"private" => bytes, "public" => SEC1 point}.
    function generate(layout as Number) as Dictionary {
        var keyPair = new Cryptography.KeyPair({:algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1});
        return {
            "private" => keyPair.getPrivateKey().getBytes(),
            "public" => fromDevicePublic(keyPair.getPublicKey().getBytes() as ByteArray, layout)
        };
    }

    function loadKeyPair(privateBytes as ByteArray) as Cryptography.KeyPair {
        return new Cryptography.KeyPair({
            :algorithm => Cryptography.KEY_PAIR_ELLIPTIC_CURVE_SECP256R1,
            :privateKey => privateBytes
        });
    }

    // Derives the 128-bit session key K shared with a vehicle, or null on failure.
    function deriveKey(privateBytes as ByteArray, vehiclePoint as ByteArray, calibration as Dictionary) as ByteArray or Null {
        if (vehiclePoint.size() != 65 || vehiclePoint[0] != 0x04) {
            return null;
        }
        var keyPair = loadKeyPair(privateBytes);
        var secret = rawSecret(keyPair.getPrivateKey(), vehiclePoint, calibration["layout"] as Number);
        if (secret == null) {
            return null;
        }
        var x = sharedX(secret, calibration["secret"] as Number);
        return x == null ? null : sessionKey(x);
    }
}

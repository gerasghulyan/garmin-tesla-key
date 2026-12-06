import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Timer;
import Toybox.WatchUi;

// Known-answer tests for every protocol building block. Runs in the simulator
// via source/Tests.mc and on the watch from the Self-test menu, because the
// watch's crypto implementation can differ from the simulator's.
//
// Vectors come from Tesla's protocol.md and from tools/vehicle-check, where
// Tesla's own vehicle-command code (acting as the car) verified the requests
// below and produced the encrypted replies.
module SelfTest {

    const VIN = "5YJ30123456789ABC";
    const KEY = "1b2fce19967b79db696f909cff89ea9a";
    const EPOCH = "4c463f9cc0d3d26906e982ed224adde6";
    const ROUTING = "2c907bd76c640d360b3027dc7404efde";
    const HANDSHAKE_UUID = "1588d5a30eabc6f8fc9a951b11f6fd11";
    const COMMAND_UUID = "58406580528b6a5301391800b4fe9b99";
    const COMMAND_NONCE = "dbf79447fa156674dae1caed";

    const HANDSHAKE_REQUEST = "320208023a1212102c907bd76c640d360b3027dc7404efde72430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e9a03101588d5a30eabc6f8fc9a951b11f6fd11";
    const SESSION_INFO_RESPONSE = "321212102c907bd76c640d360b3027dc7404efde3a0208029203101588d5a30eabc6f8fc9a951b11f6fd117a5e0806124104c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d971a104c463f9cc0d3d26906e982ed224adde6255a0a000038016a2432220a2007fc3dc1c686296f34221b28817f7b41ae3fbef0ce9c5c08523dd8899237fba2";
    const UNLOCK_REQUEST = "320208023a1212102c907bd76c640d360b3027dc7404efde52023a076a80010a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e2a390a104c463f9cc0d3d26906e982ed224adde6120cdbf79447fa156674dae1caed1807255f0a00002a10517972ca5fb7da443dead404c4c486109a031058406580528b6a5301391800b4fe9b99a00302";
    const UNLOCK_REQUEST_HASH = "05517972ca5fb7da443dead404c4c48610";
    const REPLY_SUCCESS = "321212102c907bd76c640d360b3027dc7404efde3a02080252006a244a220a0c68a193406f9925d477e56cd710011a10f437482f6bfa7722821e87436e69bbf7";
    const REPLY_NOT_IN_PARK = "321212102c907bd76c640d360b3027dc7404efde3a02080252050fccbbb3726a244a220a0ccfd1a459b036e4c112a73b3710021a10ddf235106f04106f8361ca1f3a4eb0b0";
    const ADD_KEY_REQUEST = "0a54125082014d320208092a470a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e20031802";

    const NAMES = ["SHA / HMAC", "AES-GCM", "AES-GCM Tesla", "ECDH", "Watch key", "BLE name",
                   "Handshake", "Unlock msg", "Car replies", "Pairing msg"];

    // Runs one check. Checks run one per timer tick so no single callback
    // trips the watch's execution watchdog.
    function runCheck(index as Number) as Boolean {
        try {
            switch (index) {
                case 0: return checkHashes();
                case 1: return checkGcm();
                case 2: return checkGcmTeslaVector();
                case 3: return checkEcdh();
                case 4: return checkWatchKey();
                case 5: return checkLocalName();
                case 6: return checkHandshake();
                case 7: return checkUnlockRequest();
                case 8: return checkVehicleReplies();
                default: return checkAddKeyRequest();
            }
        } catch (e) {
            return false;
        }
    }

    function hex(value as String) as ByteArray {
        return Bytes.fromHex(value);
    }

    function checkHashes() as Boolean {
        var sha = Bytes.equal(Crypto.sha256(Bytes.fromString("abc")),
            hex("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
        var sessionInfoKey = Bytes.equal(Crypto.hmacSha256(hex(KEY), Bytes.fromString("session info")),
            hex("fceb679ee7bca756fcd441bf238bf2f338629b41d9eb9c67be1b32c9672ce300"));
        return sha && sessionInfoKey;
    }

    function checkGcm() as Boolean {
        var gcm = new Crypto.AesGcm(hex(KEY));
        // Multi-block vector generated with Python's cryptography (OpenSSL).
        var plaintext = new [40]b;
        for (var i = 0; i < 40; i++) {
            plaintext[i] = i;
        }
        var aad = new [33]b;
        for (var i = 0; i < 33; i++) {
            aad[i] = 100 + i;
        }
        var nonce = hex("000102030405060708090a0b");
        var sealed = gcm.encrypt(nonce, plaintext, aad);
        var encrypts = Bytes.equal(sealed[0], hex("195d90f3873c8e05fff3d78d218771f5b031a565873e67b018485b2fa66a11e59fc8433207de19d1"))
            && Bytes.equal(sealed[1], hex("5b1682b845b5bff4fba97b2b2e31d49c"));
        var roundTrips = Bytes.equal(gcm.decrypt(nonce, sealed[0], aad, sealed[1]), plaintext);
        var tampered = sealed[1].slice(0, null);
        tampered[0] ^= 1;
        var rejectsTampering = gcm.decrypt(nonce, sealed[0], aad, tampered) == null;
        return encrypts && roundTrips && rejectsTampering;
    }

    // protocol.md "Turn HVAC on" example.
    function checkGcmTeslaVector() as Boolean {
        var metadata = hex("000105010103021135594a333031323334353637383941424303104c463f9cc0d3d26906e982ed224adde6040400000a5f050400000007070400000002ff");
        var plaintext = new Crypto.AesGcm(hex(KEY)).decrypt(hex("dbf79447fa156674dae1caed"), hex("38038e8c0f2e"),
            Crypto.sha256(metadata), hex("c228e0ff64991481db3a7bbc133696c5"));
        return Bytes.equal(plaintext, hex("120452020801"));
    }

    function checkEcdh() as Boolean {
        return Ecc.calibrate() != null;
    }

    function checkWatchKey() as Boolean {
        var cal = Ecc.calibrate();
        if (cal == null) {
            return false;
        }
        var generated = Ecc.generate(cal["layout"] as Number);
        var point = generated["public"] as ByteArray;
        return point.size() == 65 && point[0] == 0x04
            && KeyStore.reloadsTo(generated["private"] as ByteArray, point, cal);
    }

    function checkLocalName() as Boolean {
        return Tesla.localName("5YJS0000000000000").equals("S1a87a5a75f3df858C");
    }

    function checkHandshake() as Boolean {
        var request = Tesla.sessionInfoRequest(hex(Ecc.TEST_CLIENT_PUBLIC), hex(ROUTING), hex(HANDSHAKE_UUID));
        if (!Bytes.equal(request, hex(HANDSHAKE_REQUEST))) {
            return false;
        }
        var response = Tesla.parseRoutable(hex(SESSION_INFO_RESPONSE));
        if (response == null || !Bytes.equal(response["toAddress"] as ByteArray, hex(ROUTING))) {
            return false;
        }
        var encodedInfo = response["sessionInfo"] as ByteArray;
        var tag = response["sessionInfoTag"] as ByteArray;
        if (!Tesla.verifySessionInfo(hex(KEY), VIN, hex(HANDSHAKE_UUID), encodedInfo, tag)) {
            return false;
        }
        var wrongChallenge = Tesla.verifySessionInfo(hex(KEY), VIN, hex(COMMAND_UUID), encodedInfo, tag);
        var info = Tesla.parseSessionInfo(encodedInfo) as Dictionary;
        return !wrongChallenge
            && info["counter"] == 6
            && info["clockTime"] == 2650
            && info["status"] == Tesla.SESSION_STATUS_OK
            && Bytes.equal(info["epoch"] as ByteArray, hex(EPOCH))
            && Bytes.equal(info["publicKey"] as ByteArray, hex(Ecc.TEST_VEHICLE_PUBLIC));
    }

    // The session of Tesla's verified vectors, whose commands expire 5 s after the clock.
    function testSession() as Session {
        var session = new Session(VIN, hex(KEY), hex(Ecc.TEST_CLIENT_PUBLIC), {
            "epoch" => hex(EPOCH),
            "counter" => 6,
            "clockTime" => 2650
        });
        session.lifetime = Tesla.SHORT_COMMAND_LIFETIME_SECONDS;
        return session;
    }

    function checkUnlockRequest() as Boolean {
        var built = Tesla.encryptedRequest(testSession(), Tesla.rkeAction(Tesla.RKE_UNLOCK),
            hex(ROUTING), hex(COMMAND_UUID), hex(COMMAND_NONCE));
        return Bytes.equal(built["message"] as ByteArray, hex(UNLOCK_REQUEST))
            && Bytes.equal(built["requestHash"] as ByteArray, hex(UNLOCK_REQUEST_HASH));
    }

    function checkVehicleReplies() as Boolean {
        var success = Tesla.parseRoutable(hex(REPLY_SUCCESS)) as Dictionary;
        var successPlain = Tesla.decryptResponse(hex(KEY), VIN, success, hex(UNLOCK_REQUEST_HASH));
        var successResult = Tesla.parseFromVcsec(successPlain);

        var refused = Tesla.parseRoutable(hex(REPLY_NOT_IN_PARK)) as Dictionary;
        var refusedResult = Tesla.parseFromVcsec(Tesla.decryptResponse(hex(KEY), VIN, refused, hex(UNLOCK_REQUEST_HASH)));

        // A reply bound to a different request must not decrypt.
        var otherRequest = hex(UNLOCK_REQUEST_HASH);
        otherRequest[1] ^= 1;
        var rejectsForeign = Tesla.decryptResponse(hex(KEY), VIN, success, otherRequest) == null;

        return successPlain != null && successPlain.size() == 0
            && successResult.size() == 0
            && Tesla.responseCounter(success) == 1
            && refusedResult["nominalError"] == 5
            && rejectsForeign;
    }

    function checkAddKeyRequest() as Boolean {
        return Bytes.equal(Tesla.addKeyRequest(hex(Ecc.TEST_CLIENT_PUBLIC), Tesla.ROLE_DRIVER), hex(ADD_KEY_REQUEST));
    }
}

class SelfTestView extends WatchUi.View {

    private var _results as Array<Boolean> = [] as Array<Boolean>;
    private var _timer as Timer.Timer = new Timer.Timer();

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        if (_results.size() < SelfTest.NAMES.size()) {
            _timer.start(method(:runNext), 50, true);
        }
    }

    function onHide() as Void {
        _timer.stop();
    }

    function runNext() as Void {
        if (_results.size() >= SelfTest.NAMES.size()) {
            _timer.stop();
            return;
        }
        _results.add(SelfTest.runCheck(_results.size()));
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        var total = SelfTest.NAMES.size();
        if (_results.size() < total) {
            Ui.text(dc, "Testing " + (_results.size() + 1) + "/" + total, Graphics.FONT_SMALL, y);
            return;
        }
        var failed = [] as Array<String>;
        for (var i = 0; i < total; i++) {
            if (!_results[i]) {
                failed.add(SelfTest.NAMES[i]);
            }
        }
        if (failed.size() == 0) {
            y = Ui.text(dc, "ALL " + total + " PASSED", Graphics.FONT_SMALL, y);
            Ui.text(dc, "This watch can act as a Tesla key", Graphics.FONT_XTINY, y + 6);
        } else {
            y = Ui.text(dc, failed.size() + " FAILED", Graphics.FONT_SMALL, y);
            Ui.text(dc, Messages.join(failed), Graphics.FONT_XTINY, y + 6);
        }
    }
}

class SelfTestDelegate extends WatchUi.BehaviorDelegate {
    function initialize() {
        BehaviorDelegate.initialize();
    }
}

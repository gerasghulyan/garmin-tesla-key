import Toybox.Application;
import Toybox.Lang;
import Toybox.Time;
import Toybox.Test;

// Unit tests, run in the simulator with: monkeydo bin/TeslaKey-test.prg <device> -t
(:test)
function testHashes(logger as Test.Logger) as Boolean {
    return SelfTest.checkHashes();
}

(:test)
function testAesGcm(logger as Test.Logger) as Boolean {
    return SelfTest.checkGcm();
}

(:test)
function testAesGcmTeslaVector(logger as Test.Logger) as Boolean {
    return SelfTest.checkGcmTeslaVector();
}

(:test)
function testSelfTestRunsEveryCheck(logger as Test.Logger) as Boolean {
    for (var i = 0; i < SelfTest.NAMES.size(); i++) {
        if (!SelfTest.runCheck(i)) {
            logger.error("Self-test check failed: " + SelfTest.NAMES[i]);
            return false;
        }
    }
    return true;
}

(:test)
function testEcdhCalibration(logger as Test.Logger) as Boolean {
    var cal = Ecc.calibrate();
    logger.debug("ECDH calibration: " + cal);
    return cal != null;
}

(:test)
function testWatchKeyRoundTrip(logger as Test.Logger) as Boolean {
    return SelfTest.checkWatchKey();
}

(:test)
function testLocalName(logger as Test.Logger) as Boolean {
    return SelfTest.checkLocalName();
}

(:test)
function testHandshake(logger as Test.Logger) as Boolean {
    return SelfTest.checkHandshake();
}

(:test)
function testUnlockRequestMatchesTeslaVerifiedVector(logger as Test.Logger) as Boolean {
    return SelfTest.checkUnlockRequest();
}

(:test)
function testVehicleRepliesDecrypt(logger as Test.Logger) as Boolean {
    return SelfTest.checkVehicleReplies();
}

(:test)
function testAddKeyRequestMatchesTeslaClient(logger as Test.Logger) as Boolean {
    return SelfTest.checkAddKeyRequest();
}

(:test)
function testCommandPayloads(logger as Test.Logger) as Boolean {
    return Bytes.equal(Tesla.rkeAction(Tesla.RKE_UNLOCK), [0x10, 0x00]b)
        && Bytes.equal(Tesla.rkeAction(Tesla.RKE_LOCK), [0x10, 0x01]b)
        && Bytes.equal(Tesla.rkeAction(Tesla.RKE_REMOTE_DRIVE), [0x10, 0x14]b)
        && Bytes.equal(Tesla.closureMove(Tesla.CLOSURE_REAR_TRUNK), [0x22, 0x02, 0x28, 0x01]b)
        && Bytes.equal(Tesla.closureMove(Tesla.CLOSURE_FRONT_TRUNK), [0x22, 0x02, 0x30, 0x01]b)
        && Bytes.equal(Tesla.statusRequest(), [0x0a, 0x00]b);
}

(:test)
function testProtoRoundTrip(logger as Test.Logger) as Boolean {
    var encoded = Bytes.concat([
        Proto.fieldVarint(1, 300),
        Proto.fieldBytes(2, [1, 2, 3]b),
        Proto.fieldFixed32(4, 2650),
        Proto.fieldVarint(52, 2)
    ]);
    var fields = Proto.decode(encoded) as Dictionary;
    return fields[1] == 300
        && Bytes.equal(fields[2] as ByteArray, [1, 2, 3]b)
        && fields[4] == 2650
        && fields[52] == 2
        && Proto.decode([0x0a, 0x05, 0x01]b) == null;
}

(:test)
function testVehicleStatusParsing(logger as Test.Logger) as Boolean {
    // FromVCSECMessage{vehicleStatus{closureStatuses{rearTrunk: OPEN}, vehicleLockState: LOCKED, vehicleSleepStatus: ASLEEP}}
    var closures = Proto.fieldVarint(5, 1);
    var status = Bytes.concat([Proto.fieldBytes(1, closures), Proto.fieldVarint(2, 1), Proto.fieldVarint(3, 2)]);
    var result = Tesla.parseFromVcsec(Proto.fieldBytes(1, status));
    var parsed = result["vehicleStatus"] as Dictionary;
    var open = parsed["open"] as Array<String>;
    return parsed["lockState"] == 1 && parsed["sleepState"] == 2 && open.size() == 1 && open[0].equals("Trunk");
}

(:test)
function testSessionCounterNeverRollsBack(logger as Test.Logger) as Boolean {
    var session = SelfTest.testSession();
    session.nextCounter(); // 7
    session.update({"epoch" => SelfTest.hex(SelfTest.EPOCH), "counter" => 3, "clockTime" => 2700});
    var keptCounter = session.counter == 7;
    session.update({"epoch" => [9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9]b, "counter" => 3, "clockTime" => 10});
    return keptCounter && session.counter == 3;
}

// ---- KeyController state machine -------------------------------------------

(:test)
class FakeLink extends BleLink {
    var sent as Array<ByteArray> = [] as Array<ByteArray>;

    function initialize() {
        BleLink.initialize();
    }

    function connect(localName as String, listener as KeyController) as Void {
    }

    function send(message as ByteArray) as Boolean {
        sent.add(message);
        return true;
    }

    function disconnect() as Void {
    }
}

// Controller whose identifiers and nonces come from a script, so requests
// match the Tesla-verified vectors in SelfTest.
(:test)
class ScriptedController extends KeyController {
    private var _values as Array<ByteArray>;

    function initialize(link as BleLink, values as Array<String>) {
        KeyController.initialize(link);
        _values = [] as Array<ByteArray>;
        for (var i = 0; i < values.size(); i++) {
            _values.add(SelfTest.hex(values[i]));
        }
    }

    function commandLifetime() as Number {
        return Tesla.SHORT_COMMAND_LIFETIME_SECONDS;
    }

    function randomBytes(count as Number) as ByteArray {
        var value = _values.size() > 0 ? _values[0] : new [count]b;
        _values = _values.slice(1, null);
        return value;
    }
}

(:test)
class RecordingListener {
    var finished as Boolean = false;
    var success as Boolean = false;
    var title as String = "";
    var detail as String or Null;

    function initialize() {
    }

    function onStatus(text as String) as Void {
    }

    function onFinished(success as Boolean, title as String, detail as String or Null) as Void {
        finished = true;
        self.success = success;
        self.title = title;
        self.detail = detail;
    }
}

(:test)
module ControllerFixture {
    // Routing, handshake uuid, command uuid, nonce, then spares for retries.
    const UNLOCK_SCRIPT = [SelfTest.ROUTING, SelfTest.HANDSHAKE_UUID, SelfTest.COMMAND_UUID, SelfTest.COMMAND_NONCE,
                           SelfTest.COMMAND_UUID, SelfTest.COMMAND_NONCE];

    // Installs Tesla's documented test key as the watch key and one car.
    function install(paired as Boolean) as Void {
        Application.Storage.clearValues();
        Application.Storage.setValue(KeyStore.KEY_PRIVATE,
            Bytes.toHex(Ecc.privateFromBigEndian(SelfTest.hex(Ecc.TEST_CLIENT_PRIVATE), 0)));
        Application.Storage.setValue(KeyStore.KEY_PUBLIC, Ecc.TEST_CLIENT_PUBLIC);
        KeyStore.saveCars([{
            "name" => "Model Y",
            "vin" => SelfTest.VIN,
            "role" => Tesla.ROLE_DRIVER,
            "vehicleKey" => paired ? Ecc.TEST_VEHICLE_PUBLIC : null
        }]);
    }

    function reply(extra as ByteArray) as ByteArray {
        return Bytes.concat([
            Proto.fieldBytes(6, Tesla.destinationAddress(SelfTest.hex(SelfTest.ROUTING))),
            Proto.fieldBytes(7, Tesla.destinationDomain(Tesla.DOMAIN_VEHICLE_SECURITY)),
            extra
        ]);
    }

    // Starts an unlock and completes the handshake. Returns [controller, link, listener].
    function unlockAfterHandshake() as Array {
        install(true);
        var link = new FakeLink();
        var listener = new RecordingListener();
        var controller = new ScriptedController(link, UNLOCK_SCRIPT);
        controller.start(KeyController.OP_UNLOCK, 0, listener);
        controller.onLinkReady();
        controller.onLinkMessage(SelfTest.hex(SelfTest.SESSION_INFO_RESPONSE));
        return [controller, link, listener];
    }
}

(:test)
function testUnlockFlowSucceeds(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var link = parts[1] as FakeLink;
    var listener = parts[2] as RecordingListener;
    var requestsMatch = link.sent.size() == 2
        && Bytes.equal(link.sent[0], SelfTest.hex(SelfTest.HANDSHAKE_REQUEST))
        && Bytes.equal(link.sent[1], SelfTest.hex(SelfTest.UNLOCK_REQUEST));
    (parts[0] as KeyController).onLinkMessage(SelfTest.hex(SelfTest.REPLY_SUCCESS));
    return requestsMatch && listener.finished && listener.success && listener.title.equals("Unlocked");
}

(:test)
function testUnlockReportsCarRefusal(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    (parts[0] as KeyController).onLinkMessage(SelfTest.hex(SelfTest.REPLY_NOT_IN_PARK));
    var listener = parts[2] as RecordingListener;
    return listener.finished && !listener.success && listener.title.equals("Car not in Park");
}

(:test)
function testForgedAndForeignRepliesAreIgnored(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var listener = parts[2] as RecordingListener;

    var tampered = SelfTest.hex(SelfTest.REPLY_SUCCESS);
    tampered[tampered.size() - 1] ^= 1;
    controller.onLinkMessage(tampered);

    var otherConnection = Bytes.concat([
        Proto.fieldBytes(6, Tesla.destinationAddress(SelfTest.hex(SelfTest.COMMAND_UUID))),
        Proto.fieldBytes(7, Tesla.destinationDomain(Tesla.DOMAIN_VEHICLE_SECURITY))
    ]);
    controller.onLinkMessage(otherConnection);
    controller.onLinkMessage(Proto.fieldBytes(7, Tesla.destinationDomain(Tesla.DOMAIN_VEHICLE_SECURITY)));
    controller.onLinkMessage([0xFF, 0xFF]b);
    var ignored = !listener.finished;

    controller.onLinkMessage(SelfTest.hex(SelfTest.REPLY_SUCCESS));
    return ignored && listener.success;
}

(:test)
function testUnsignedReplyIsReportedAsUnverified(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    (parts[0] as KeyController).onLinkMessage(ControllerFixture.reply([]b));
    var listener = parts[2] as RecordingListener;
    return listener.success && listener.detail != null && (listener.detail as String).find("not signed") != null;
}

(:test)
function testBusyReplyRetriesWithNewCounter(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as ScriptedController;
    var link = parts[1] as FakeLink;
    var listener = parts[2] as RecordingListener;
    controller.onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(1, Tesla.OPERATION_WAIT))));
    var waiting = !listener.finished && link.sent.size() == 2;
    controller.retryStep();
    var resent = Tesla.parseRoutable(link.sent[2]) as Dictionary;
    var gcm = Proto.decode(Proto.getBytes(Proto.decode(link.sent[2]), 13)) as Dictionary;
    var counter = Proto.getNumber(Proto.getMessage(gcm, 5), 3, 0);
    controller.cancel();
    return waiting && link.sent.size() == 3 && resent != null && counter == 8;
}

(:test)
function testTemporaryFaultRetriesAndPermanentFaultFails(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var listener = parts[2] as RecordingListener;
    controller.onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(2, 1))));
    var retried = !listener.finished;
    controller.onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(2, 21))));
    return retried && listener.finished && !listener.success && listener.title.equals("Mobile access disabled in car");
}

(:test)
function testUnpairedCarIsRefusedBeforeConnecting(logger as Test.Logger) as Boolean {
    ControllerFixture.install(false);
    var link = new FakeLink();
    var listener = new RecordingListener();
    new KeyController(link).start(KeyController.OP_UNLOCK, 0, listener);
    return listener.finished && !listener.success && listener.title.equals("Not paired");
}

(:test)
function testPairingWaitsForCardThenPinsCarKey(logger as Test.Logger) as Boolean {
    ControllerFixture.install(false);
    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, [SelfTest.ROUTING, SelfTest.HANDSHAKE_UUID]);
    controller.start(KeyController.OP_PAIR, 0, listener);
    controller.onLinkReady();
    var sentAddKey = link.sent.size() == 1 && Bytes.equal(link.sent[0], SelfTest.hex(SelfTest.ADD_KEY_REQUEST));

    // Interim "waiting for card" status must not end the wait.
    var whitelistNone = Proto.fieldBytes(3, Proto.fieldVarint(1, 0));
    controller.onLinkMessage(Proto.fieldBytes(4, Bytes.concat([Proto.fieldVarint(1, Tesla.OPERATION_WAIT), whitelistNone])));
    var stillWaiting = link.sent.size() == 1 && !listener.finished;

    controller.onLinkMessage(Proto.fieldBytes(4, whitelistNone));
    var verifying = link.sent.size() == 2 && Bytes.equal(link.sent[1], SelfTest.hex(SelfTest.HANDSHAKE_REQUEST));

    controller.onLinkMessage(SelfTest.hex(SelfTest.SESSION_INFO_RESPONSE));
    var car = KeyStore.getCar(0) as Dictionary;
    return sentAddKey && stillWaiting && verifying && listener.success && listener.title.equals("Paired")
        && Ecc.TEST_VEHICLE_PUBLIC.equals(car["vehicleKey"]);
}

(:test)
function testReAddingCarKeepsPinnedKey(logger as Test.Logger) as Boolean {
    ControllerFixture.install(true);
    KeyStore.putCar({"name" => "Model 3", "vin" => SelfTest.VIN, "role" => Tesla.ROLE_DRIVER, "vehicleKey" => null});
    var car = KeyStore.getCar(0) as Dictionary;
    return KeyStore.carCount() == 1 && Ecc.TEST_VEHICLE_PUBLIC.equals(car["vehicleKey"]);
}

(:test)
function testNoCommandReplyReconnectsForRepeatableCommands(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var listener = parts[2] as RecordingListener;
    controller.onLinkSent();
    controller.onTimeout();
    var reconnecting = !listener.finished && controller.isBusy();
    controller.cancel();
    return reconnecting;
}

(:test)
function testAttemptsRunOut(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var listener = parts[2] as RecordingListener;
    controller.onLinkError("Car disconnected");   // attempt 2
    controller.onLinkReady();
    controller.onLinkError("Car disconnected");   // attempt 3
    controller.onLinkReady();
    controller.onLinkError("Car disconnected");   // none left
    return listener.finished && !listener.success && listener.title.equals("Car disconnected");
}

(:test)
function testTrunkNeverReconnects(logger as Test.Logger) as Boolean {
    ControllerFixture.install(true);
    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, ControllerFixture.UNLOCK_SCRIPT);
    controller.start(KeyController.OP_TRUNK, 0, listener);
    controller.onLinkReady();
    controller.onLinkMessage(SelfTest.hex(SelfTest.SESSION_INFO_RESPONSE));
    controller.onLinkSent();
    controller.onTimeout();
    return listener.finished && !listener.success && listener.title.equals("No response");
}

(:test)
function testGarbledReplyReportsSentNotFailed(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var listener = parts[2] as RecordingListener;
    var garbled = Bytes.concat([[0x32, 0x12, 0x12, 0x10]b, SelfTest.hex(SelfTest.ROUTING).slice(0, 8), [0xFF, 0xFF, 0x07]b]);
    controller.onLinkMessage(garbled);
    controller.onLinkSent();
    controller.onTimeout();
    return listener.finished && !listener.success && listener.title.equals("Not confirmed");
}

(:test)
function testUnsignedReplyIsIgnoredOnceTheCarSignsReplies(logger as Test.Logger) as Boolean {
    var first = ControllerFixture.unlockAfterHandshake();
    (first[0] as KeyController).onLinkMessage(SelfTest.hex(SelfTest.REPLY_SUCCESS));
    var learned = (KeyStore.getCar(0) as Dictionary)["signsReplies"] == true;

    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, [SelfTest.ROUTING, SelfTest.COMMAND_UUID, SelfTest.COMMAND_NONCE]);
    controller.start(KeyController.OP_LOCK, 0, listener);
    controller.onLinkReady();
    controller.onLinkMessage(ControllerFixture.reply([]b));   // unsigned "done"
    var ignored = !listener.finished;
    controller.cancel();
    return learned && ignored;
}

(:test)
function testUnsignedReplyIsIgnoredOnACachedSession(logger as Test.Logger) as Boolean {
    var first = ControllerFixture.unlockAfterHandshake();
    (first[0] as KeyController).cancel();   // session cached, car never signed a reply yet
    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, [SelfTest.ROUTING, SelfTest.COMMAND_UUID, SelfTest.COMMAND_NONCE]);
    controller.start(KeyController.OP_UNLOCK, 0, listener);
    controller.onLinkReady();
    controller.onLinkMessage(ControllerFixture.reply([]b));
    var ignored = !listener.finished;
    controller.cancel();
    return ignored;
}

(:test)
function testCarClockReplacesACachedClock(logger as Test.Logger) as Boolean {
    var session = sessionFromCache(SelfTest.VIN, SelfTest.hex(SelfTest.KEY), SelfTest.hex(Ecc.TEST_CLIENT_PUBLIC),
        {"epoch" => SelfTest.EPOCH, "counter" => 6, "clockOffset" => 999999 - Time.now().value()}) as Session;
    session.update({"epoch" => SelfTest.hex(SelfTest.EPOCH), "counter" => 6, "clockTime" => 2650});
    return session.vehicleTime() < 3000 && !session.fromCache;
}

(:test)
function testPermanentFaultForgetsTheSession(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    (parts[0] as KeyController).onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(2, 21))));
    return (KeyStore.getCar(0) as Dictionary)["session"] == null;
}

(:test)
function testWriteModeIsLearned(logger as Test.Logger) as Boolean {
    ControllerFixture.unlockAfterHandshake();
    var learnedFast = "fast".equals(KeyStore.writeMode());

    ControllerFixture.install(true);
    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, ControllerFixture.UNLOCK_SCRIPT);
    controller.start(KeyController.OP_UNLOCK, 0, listener);
    controller.onLinkReady();
    controller.onLinkSent();
    controller.onTimeout();
    var learnedSafe = "safe".equals(KeyStore.writeMode()) && !listener.finished;
    controller.cancel();
    return learnedFast && learnedSafe;
}

(:test)
function testTooLongLifetimeFallsBackToShort(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var link = parts[1] as FakeLink;
    controller.onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(2, Tesla.FAULT_TIME_TO_LIVE_TOO_LONG))));
    controller.retryStep();
    var gcm = Proto.getMessage(Proto.decode(Proto.getBytes(Proto.decode(link.sent[2]), 13)), 5);
    var expires = Proto.getNumber(gcm, 4, 0);
    controller.cancel();
    return link.sent.size() == 3 && expires <= 2650 + Tesla.SHORT_COMMAND_LIFETIME_SECONDS + 1;
}

(:test)
function testCommandErrorWithoutDetailsFails(logger as Test.Logger) as Boolean {
    var parts = ControllerFixture.unlockAfterHandshake();
    var controller = parts[0] as KeyController;
    var listener = parts[2] as RecordingListener;
    // Unsigned FromVCSECMessage{commandStatus{operationStatus: ERROR}}
    controller.onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(10,
        Proto.fieldBytes(4, Proto.fieldVarint(1, Tesla.OPERATION_ERROR)))));
    return listener.finished && !listener.success && listener.title.equals("Car refused command");
}

(:test)
function testTrunkIsNotRetriedAfterTimeout(logger as Test.Logger) as Boolean {
    ControllerFixture.install(true);
    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, ControllerFixture.UNLOCK_SCRIPT);
    controller.start(KeyController.OP_TRUNK, 0, listener);
    controller.onLinkReady();
    controller.onLinkMessage(SelfTest.hex(SelfTest.SESSION_INFO_RESPONSE));
    controller.onLinkMessage(ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(2, 2))));
    return listener.finished && !listener.success && link.sent.size() == 2;
}

(:test)
function testPairingVerifyGivesUpWhenKeyNeverAppears(logger as Test.Logger) as Boolean {
    ControllerFixture.install(false);
    var link = new FakeLink();
    var listener = new RecordingListener();
    var controller = new ScriptedController(link, [SelfTest.ROUTING]);
    controller.start(KeyController.OP_PAIR, 0, listener);
    controller.onLinkReady();
    controller.onLinkMessage(Proto.fieldBytes(4, Proto.fieldBytes(3, Proto.fieldVarint(1, 0))));
    var notOnWhitelist = ControllerFixture.reply(Proto.fieldBytes(12, Proto.fieldVarint(2, Tesla.FAULT_UNKNOWN_KEY_ID)));
    for (var i = 0; i < 5; i++) { // more than KeyController.PAIR_VERIFY_ATTEMPTS
        controller.onLinkMessage(notOnWhitelist);
        if (!listener.finished) {
            controller.retryStep();
        }
    }
    return listener.finished && !listener.success && listener.title.equals("Not paired")
        && KeyStore.getCar(0)["vehicleKey"] == null;
}

function commandCounter(message as ByteArray) as Number {
    var signature = Proto.decode(Proto.getBytes(Proto.decode(message), 13));
    return Proto.getNumber(Proto.getMessage(signature, 5), 3, -1);
}

(:test)
function testCachedSessionSkipsTheHandshake(logger as Test.Logger) as Boolean {
    var first = ControllerFixture.unlockAfterHandshake();
    (first[0] as KeyController).cancel();   // saves the session, counter 7 used

    var link = new FakeLink();
    var listener = new RecordingListener();
    // No handshake: routing address, then the command's uuid and nonce.
    var controller = new ScriptedController(link, [SelfTest.ROUTING, SelfTest.COMMAND_UUID, SelfTest.COMMAND_NONCE]);
    controller.start(KeyController.OP_UNLOCK, 0, listener);
    controller.onLinkReady();
    var skipped = link.sent.size() == 1 && commandCounter(link.sent[0]) == 8;
    controller.cancel();
    return skipped;
}

(:test)
function testPressDuringPrepareUsesTheReadyConnection(logger as Test.Logger) as Boolean {
    ControllerFixture.install(true);
    var link = new FakeLink();
    var controller = new ScriptedController(link, ControllerFixture.UNLOCK_SCRIPT);
    controller.prepare(0);
    controller.onLinkReady();
    var handshook = link.sent.size() == 1 && Bytes.equal(link.sent[0], SelfTest.hex(SelfTest.HANDSHAKE_REQUEST));
    controller.onLinkMessage(SelfTest.hex(SelfTest.SESSION_INFO_RESPONSE));
    var waiting = link.sent.size() == 1 && controller.isBusy();

    var listener = new RecordingListener();
    controller.start(KeyController.OP_UNLOCK, 0, listener);
    var sentAtOnce = link.sent.size() == 2 && Bytes.equal(link.sent[1], SelfTest.hex(SelfTest.UNLOCK_REQUEST));
    controller.onLinkMessage(SelfTest.hex(SelfTest.REPLY_SUCCESS));
    return handshook && waiting && sentAtOnce && listener.success && listener.title.equals("Unlocked");
}

(:test)
function testPressWhilePreparingContinuesTheSameConnection(logger as Test.Logger) as Boolean {
    ControllerFixture.install(true);
    var link = new FakeLink();
    var controller = new ScriptedController(link, ControllerFixture.UNLOCK_SCRIPT);
    controller.prepare(0);
    var listener = new RecordingListener();
    controller.start(KeyController.OP_UNLOCK, 0, listener);   // still connecting
    controller.onLinkReady();
    controller.onLinkMessage(SelfTest.hex(SelfTest.SESSION_INFO_RESPONSE));
    controller.onLinkMessage(SelfTest.hex(SelfTest.REPLY_SUCCESS));
    return link.sent.size() == 2 && listener.success;
}

(:test)
function testPrepareNeedsAPairedCar(logger as Test.Logger) as Boolean {
    ControllerFixture.install(false);
    var controller = new KeyController(new FakeLink());
    controller.prepare(0);
    return !controller.isBusy();
}

(:test)
function testUpdateModeIsLearnedFromTheFirstMessage(logger as Test.Logger) as Boolean {
    ControllerFixture.unlockAfterHandshake();
    return "notify".equals(KeyStore.rxMode());
}

// ---- BLE framing -------------------------------------------------------------

(:test)
class CapturingController extends KeyController {
    var messages as Array<ByteArray> = [] as Array<ByteArray>;

    function initialize(link as BleLink) {
        KeyController.initialize(link);
    }

    function onLinkMessage(message as ByteArray) as Void {
        messages.add(message);
    }
}

(:test)
function testBleReassemblesSplitAndCoalescedFrames(logger as Test.Logger) as Boolean {
    var link = new BleLink();
    var capture = new CapturingController(link);
    link.attachListener(capture);
    link.receive([0x00, 0x03, 0xAA]b);
    link.receive([0xBB, 0xCC, 0x00, 0x01, 0xDD, 0x00]b);
    link.receive([0x02, 0x01, 0x02]b);
    return capture.messages.size() == 3
        && Bytes.equal(capture.messages[0], [0xAA, 0xBB, 0xCC]b)
        && Bytes.equal(capture.messages[1], [0xDD]b)
        && Bytes.equal(capture.messages[2], [0x01, 0x02]b);
}

(:test)
function testBleDropsOversizedFrame(logger as Test.Logger) as Boolean {
    var link = new BleLink();
    var capture = new CapturingController(link);
    link.attachListener(capture);
    link.receive([0xFF, 0xFF, 0x01]b);
    link.receive([0x00, 0x01, 0x07]b);
    return capture.messages.size() == 1 && Bytes.equal(capture.messages[0], [0x07]b);
}

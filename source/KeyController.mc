import Toybox.Lang;
import Toybox.Timer;

// Interface implemented by the view that displays an operation's progress.
typedef OperationListener as interface {
    function onStatus(text as String) as Void;
    function onFinished(success as Boolean, title as String, detail as String or Null) as Void;
};

// Runs one operation against one car: connect over BLE, authenticate, send the
// command and interpret the vehicle's reply. One operation at a time.
//
// Reply handling follows Tesla's Go client (internal/dispatcher, pkg/vehicle):
// messages for other requests or that fail to decrypt are dropped rather than
// treated as errors, and temporary faults are retried.
class KeyController {

    enum Operation {
        OP_UNLOCK,
        OP_LOCK,
        OP_TRUNK,
        OP_FRUNK,
        OP_DRIVE,
        OP_STATUS,
        OP_PAIR,
        // Connect and authenticate ahead of a button press (see prepare).
        OP_PREPARE
    }

    enum Phase {
        PHASE_IDLE,
        PHASE_CONNECTING,
        PHASE_HANDSHAKE,
        PHASE_COMMAND,
        PHASE_STATUS,
        PHASE_PAIR_WAIT,
        PHASE_PAIR_VERIFY,
        // Connected with a session, waiting for a command.
        PHASE_READY
    }

    const CONNECT_TIMEOUT_MS = 25000;
    // Counted from the moment the last chunk is written (see onLinkSent).
    const RESPONSE_TIMEOUT_MS = 10000;
    // Sending itself: 20-byte chunks at roughly 0.75 s each.
    const SEND_TIMEOUT_MS = 30000;
    const PAIR_TIMEOUT_MS = 60000;
    const RETRY_DELAY_MS = 1000;
    const PAIR_VERIFY_DELAY_MS = 2000;
    const MAX_RETRIES = 3;
    // Connections per operation for commands that are safe to repeat (see canReconnect).
    const MAX_ATTEMPTS = 3;
    const PAIR_VERIFY_ATTEMPTS = 3;
    // A prepared connection is closed after this long unused, freeing one of the car's slots.
    const READY_IDLE_MS = 60000;

    private var _link as BleLink;
    private var _timer as Timer.Timer;
    private var _listener as OperationListener or Null;
    private var _op as Operation = OP_UNLOCK;
    private var _phase as Phase = PHASE_IDLE;
    private var _carIndex as Number = 0;
    private var _car as Dictionary = {};
    private var _routingAddress as ByteArray = []b;
    private var _uuid as ByteArray = []b;
    private var _requestHash as ByteArray = []b;
    private var _session as Session or Null;
    private var _retries as Number = 0;
    private var _verifyAttempts as Number = 0;
    private var _responseSeen as Boolean = false;
    private var _lastResponseCounter as Number = 0;
    private var _replyTimeoutMs as Number = RESPONSE_TIMEOUT_MS;
    private var _attempt as Number = 1;
    private var _garbled as Boolean = false;
    private var _fastWrites as Boolean = false;
    private var _sessionFromCache as Boolean = false;
    private var _receivedAny as Boolean = false;

    function initialize(link as BleLink) {
        _link = link;
        _timer = new Timer.Timer();
    }

    function isBusy() as Boolean {
        return _phase != PHASE_IDLE;
    }

    // Connects to the car and makes a session ready, so the next button press only sends the
    // command. Runs silently; start() takes the connection over.
    function prepare(carIndex as Number) as Void {
        var car = KeyStore.getCar(carIndex);
        if (isBusy() || car == null || car["vehicleKey"] == null || !KeyStore.hasWatchKey()) {
            return;
        }
        _listener = null;
        begin(OP_PREPARE, carIndex, car);
    }

    function start(op as Operation, carIndex as Number, listener as OperationListener) as Void {
        if (_op == OP_PREPARE && isBusy()) {
            if (_carIndex == carIndex && op != OP_PAIR) {
                adopt(op, listener);
                return;
            }
            finish(false, "Cancelled", null);
        }
        if (isBusy()) {
            listener.onFinished(false, "Busy", "Another action is still running");
            return;
        }
        var car = KeyStore.getCar(carIndex);
        if (car == null) {
            listener.onFinished(false, "No car", "Add a car first");
            return;
        }
        if (op != OP_STATUS && op != OP_PAIR && car["vehicleKey"] == null) {
            listener.onFinished(false, "Not paired", "Pair this car first in Cars & pairing");
            return;
        }
        if (op != OP_STATUS && !KeyStore.ensureWatchKey()) {
            listener.onFinished(false, "Not supported", "This watch failed the crypto self-test");
            return;
        }
        _listener = listener;
        begin(op, carIndex, car);
    }

    private function begin(op as Operation, carIndex as Number, car as Dictionary) as Void {
        _op = op;
        _car = car;
        _carIndex = carIndex;
        _session = null;
        _retries = 0;
        _verifyAttempts = 0;
        _attempt = 1;
        // Pairing always writes with response: it is rare and must not depend on the experiment.
        _fastWrites = op != OP_PAIR && !"safe".equals(KeyStore.writeMode());
        _link.setFastWrites(_fastWrites);
        _link.setPreferIndications(op == OP_PAIR || "indicate".equals(KeyStore.rxMode()));
        _link.setQuickDiscovery(car["vehicleKey"] != null && op != OP_PAIR);
        _routingAddress = randomBytes(16);
        _phase = PHASE_CONNECTING;
        Log.write("start op=" + op + " car=" + KeyStore.carLabel(car) + " name=" + Tesla.localName(car["vin"] as String)
            + " pinned=" + (car["vehicleKey"] != null));
        status("Searching for car");
        arm(CONNECT_TIMEOUT_MS);
        _link.connect(Tesla.localName(_car["vin"] as String), self);
    }

    // A button press during or after prepare(): continue on its connection.
    private function adopt(op as Operation, listener as OperationListener) as Void {
        Log.write("adopting prepared connection for op=" + op + " phase=" + _phase);
        _op = op;
        _listener = listener;
        _attempt = 1;
        _retries = 0;
        if (_phase == PHASE_READY) {
            if (op == OP_STATUS) {
                sendStatusRequest();
            } else {
                sendCommand();
            }
        } else {
            status(_phase == PHASE_CONNECTING ? "Searching for car" : "Authenticating");
        }
    }

    // The session is ready: wait for a command when preparing, else send the operation's.
    private function sessionReady() as Void {
        if (_op == OP_PREPARE) {
            _phase = PHASE_READY;
            Log.write("ready");
            arm(READY_IDLE_MS);
        } else if (_op == OP_STATUS) {
            sendStatusRequest();
        } else {
            sendCommand();
        }
    }

    function cancel() as Void {
        if (isBusy()) {
            _listener = null;
            finish(false, "Cancelled", null);
        }
    }

    // Seconds a command stays valid; tests use Tesla's verified vectors' 5 s.
    function commandLifetime() as Number {
        return _fastWrites ? Tesla.COMMAND_LIFETIME_SECONDS : Tesla.SLOW_COMMAND_LIFETIME_SECONDS;
    }

    // Source of request identifiers and nonces; tests substitute fixed values.
    function randomBytes(count as Number) as ByteArray {
        return Crypto.randomBytes(count);
    }

    // ---- BleLink callbacks --------------------------------------------------

    function onLinkReady() as Void {
        Log.write("link ready, phase=" + _phase);
        _receivedAny = false;
        if (_op != OP_STATUS && _op != OP_PAIR && useCachedSession()) {
            sessionReady();
        } else if (_op == OP_STATUS) {
            sendStatusRequest();
        } else if (_op == OP_PAIR) {
            _phase = PHASE_PAIR_WAIT;
            status("Tap key card on the console, then confirm on the car screen");
            transmit(Tesla.addKeyRequest(KeyStore.watchPublicKey(), _car["role"] as Number), PAIR_TIMEOUT_MS);
        } else {
            startHandshake(PHASE_HANDSHAKE);
        }
    }

    function onLinkMessage(message as ByteArray) as Void {
        Log.bytes("rx phase=" + _phase, message);
        if (!_receivedAny) {
            _receivedAny = true;
            if (KeyStore.rxMode() == null && _op != OP_PAIR) {
                KeyStore.setRxMode(_link.usingIndications() ? "indicate" : "notify");
            }
        }
        switch (_phase) {
            case PHASE_HANDSHAKE:
            case PHASE_PAIR_VERIFY:
                handleSessionInfo(message);
                break;
            case PHASE_COMMAND:
                handleCommandResponse(message);
                break;
            case PHASE_STATUS:
                handleStatus(message);
                break;
            case PHASE_PAIR_WAIT:
                handlePairProgress(message);
                break;
        }
    }

    // The last chunk of the current message is written: start waiting for the reply.
    function onLinkSent() as Void {
        if (isBusy()) {
            arm(_replyTimeoutMs);
        }
    }

    function onLinkError(reason as String) as Void {
        Log.write("link error: " + reason);
        if (isBusy() && !reconnect(reason)) {
            finish(false, reason, null);
        }
    }

    // ---- Timer callbacks ----------------------------------------------------

    function onTimeout() as Void {
        Log.write("timeout in phase=" + _phase);
        if (!_receivedAny && _phase != PHASE_CONNECTING && _phase != PHASE_READY
                && KeyStore.rxMode() == null && !_link.usingIndications()) {
            // Nothing arrived as notifications (the car sends something every second or two).
            KeyStore.setRxMode("indicate");
            _link.setPreferIndications(true);
        }
        if (_phase == PHASE_COMMAND && _sessionFromCache && !_garbled) {
            // A reused session the car ignores: authenticate afresh next time.
            forgetSession();
        }
        switch (_phase) {
            case PHASE_READY:
                finish(false, "Idle", null);
                return;
            case PHASE_CONNECTING:
                finish(false, "Car not found", "Move closer to the car and try again");
                break;
            case PHASE_PAIR_WAIT:
                // The car may have enrolled the key without a reply we recognised.
                startHandshake(PHASE_PAIR_VERIFY);
                break;
            case PHASE_IDLE:
                break;
            case PHASE_HANDSHAKE:
                if (_fastWrites && KeyStore.writeMode() == null) {
                    // The car never answered fast-written chunks: write with response from now on.
                    KeyStore.setWriteMode("safe");
                    _fastWrites = false;
                    _link.setFastWrites(false);
                }
                if (!reconnect("no handshake reply")) {
                    finish(false, "No response", "The car did not answer. Try again");
                }
                break;
            case PHASE_COMMAND:
                if (_garbled) {
                    finish(false, "Not confirmed", Messages.sentText(_op) + "; the car's reply was unreadable. Check the car");
                } else if (!reconnect("no command reply")) {
                    finish(false, "No response", "The car did not answer. Try again");
                }
                break;
            default:
                if (!reconnect("no reply")) {
                    finish(false, "No response", "The car did not answer. Try again");
                }
                break;
        }
    }

    function retryStep() as Void {
        switch (_phase) {
            case PHASE_COMMAND:
                sendCommand();
                break;
            case PHASE_STATUS:
                sendStatusRequest();
                break;
            case PHASE_HANDSHAKE:
            case PHASE_PAIR_VERIFY:
                startHandshake(_phase);
                break;
        }
    }

    // ---- Steps --------------------------------------------------------------

    private function sendStatusRequest() as Void {
        _phase = PHASE_STATUS;
        status("Reading status");
        _uuid = randomBytes(16);
        transmit(Tesla.plainRequest(Tesla.statusRequest(), _routingAddress, _uuid), RESPONSE_TIMEOUT_MS);
    }

    private function startHandshake(phase as Phase) as Void {
        _phase = phase;
        status(phase == PHASE_PAIR_VERIFY ? "Checking pairing" : "Authenticating");
        _uuid = randomBytes(16);
        transmit(Tesla.sessionInfoRequest(KeyStore.watchPublicKey(), _routingAddress, _uuid), RESPONSE_TIMEOUT_MS);
    }

    private function sendCommand() as Void {
        _phase = PHASE_COMMAND;
        _garbled = false;
        _uuid = randomBytes(16);
        _responseSeen = false;
        var built = Tesla.encryptedRequest(_session as Session, commandPayload(), _routingAddress, _uuid, randomBytes(12));
        _requestHash = built["requestHash"] as ByteArray;
        saveSession(); // the counter just used must never be reused
        status(Messages.progressText(_op));
        transmit(built["message"] as ByteArray, RESPONSE_TIMEOUT_MS);
    }

    // Schedules retryStep() for a temporary failure, or finishes once retries
    // are exhausted.
    private function retryOrFail(title as String, delayMs as Number) as Void {
        Log.write("retry " + _retries + " after: " + title);
        if (_retries >= MAX_RETRIES) {
            finish(false, title, "Try again in a moment");
            return;
        }
        _retries++;
        _timer.stop();
        _timer.start(method(:retryStep), delayMs, false);
    }

    private function handleSessionInfo(message as ByteArray) as Void {
        var response = Tesla.parseRoutable(message);
        if (response == null || !fromCar(response)) {
            logIgnored(response);
            return;
        }
        var fault = response["fault"] as Number;
        Log.write("handshake reply fault=" + fault + " op=" + response["operationStatus"]
            + " hasInfo=" + (response["sessionInfo"] != null) + " hasTag=" + (response["sessionInfoTag"] != null));
        if (fault != 0 && fault != Tesla.FAULT_UNKNOWN_KEY_ID) {
            if (isTemporaryFault(fault)) {
                retryOrFail(Messages.fault(fault), RETRY_DELAY_MS);
            } else {
                finish(false, Messages.fault(fault), null);
            }
            return;
        }
        if (response["operationStatus"] == Tesla.OPERATION_WAIT) {
            retryOrFail("Car busy", RETRY_DELAY_MS);
            return;
        }
        var encodedInfo = response["sessionInfo"] as ByteArray or Null;
        var info = encodedInfo != null ? Tesla.parseSessionInfo(encodedInfo) : null;
        if (fault == Tesla.FAULT_UNKNOWN_KEY_ID
                || (info != null && (info["status"] as Number) == Tesla.SESSION_STATUS_KEY_NOT_ON_WHITELIST)) {
            handleNotPaired();
            return;
        }
        var vehicleKey = info != null ? info["publicKey"] as ByteArray or Null : null;
        if (info == null || vehicleKey == null || vehicleKey.size() != 65) {
            Log.write("session info unusable");
            return;
        }
        Log.write("session info counter=" + info["counter"] + " clock=" + info["clockTime"] + " status=" + info["status"]);
        Log.bytes("vehicle public key", vehicleKey);

        // The car's key is pinned when pairing completes; afterwards only that key is trusted.
        var pinned = _car["vehicleKey"] as String or Null;
        if (pinned != null && !Bytes.equal(Bytes.fromHex(pinned), vehicleKey)) {
            finish(false, "Car identity changed", "Remove this car and pair again");
            return;
        }
        if (pinned == null && _phase != PHASE_PAIR_VERIFY) {
            finish(false, "Not paired", "Pair this car first in Cars & pairing");
            return;
        }
        var key = deriveKey(vehicleKey);
        if (key == null) {
            finish(false, "Key agreement failed", null);
            return;
        }
        if (!Tesla.verifySessionInfo(key, _car["vin"] as String, _uuid, encodedInfo as ByteArray,
                response["sessionInfoTag"] as ByteArray or Null)) {
            Log.write("session info tag did not verify");
            return; // not a valid answer to this handshake
        }
        if (_phase == PHASE_PAIR_VERIFY) {
            KeyStore.updateCar(_carIndex, "vehicleKey", Bytes.toHex(vehicleKey));
            finish(true, "Paired", KeyStore.carLabel(_car));
            return;
        }
        if (_fastWrites && KeyStore.writeMode() == null) {
            KeyStore.setWriteMode("fast");
        }
        _session = new Session(_car["vin"] as String, key, KeyStore.watchPublicKey(), info);
        (_session as Session).lifetime = commandLifetime();
        _sessionFromCache = false;
        saveSession();
        sessionReady();
    }

    private function handleNotPaired() as Void {
        if (_phase != PHASE_PAIR_VERIFY) {
            finish(false, "Watch not paired", "Pair it with this car in Cars & pairing");
        } else if (_verifyAttempts < PAIR_VERIFY_ATTEMPTS) {
            // The car can take a moment to apply a newly approved key.
            _verifyAttempts++;
            _timer.stop();
            _timer.start(method(:retryStep), PAIR_VERIFY_DELAY_MS, false);
        } else {
            finish(false, "Not paired", "Tap the key card when asked, then try again");
        }
    }

    private function handleCommandResponse(message as ByteArray) as Void {
        var response = Tesla.parseRoutable(message);
        if (response == null || !fromCar(response)) {
            logIgnored(response);
            if (mentionsUs(message)) {
                // With 20-byte chunks the car's reply can interleave with its periodic broadcasts.
                Log.write("reply looks garbled");
                _garbled = true;
            }
            return;
        }
        var session = _session as Session;
        Log.write("command reply fault=" + response["fault"] + " op=" + response["operationStatus"]
            + " encrypted=" + (response["responseGcm"] != null) + " hasInfo=" + (response["sessionInfo"] != null));
        var fault = response["fault"] as Number;
        if (fault != 0) {
            var encodedInfo = response["sessionInfo"] as ByteArray or Null;
            if (encodedInfo != null && Tesla.verifySessionInfo(session.key, session.vin, _uuid, encodedInfo,
                    response["sessionInfoTag"] as ByteArray or Null)) {
                var info = Tesla.parseSessionInfo(encodedInfo);
                if (info != null) {
                    session.update(info);
                }
            }
            if (fault == Tesla.FAULT_TIME_TO_LIVE_TOO_LONG && session.lifetime != Tesla.SHORT_COMMAND_LIFETIME_SECONDS) {
                session.lifetime = Tesla.SHORT_COMMAND_LIFETIME_SECONDS;
            }
            if (isTemporaryFault(fault) && !mayHaveMovedClosure(fault)) {
                retryOrFail(Messages.fault(fault), RETRY_DELAY_MS);
            } else {
                forgetSession();
                finish(false, Messages.fault(fault), isClosureOp() ? "Check the trunk before trying again" : null);
            }
            return;
        }
        if (response["operationStatus"] == Tesla.OPERATION_WAIT) {
            retryOrFail("Car busy", RETRY_DELAY_MS);
            return;
        }

        var plaintext = response["payload"] as ByteArray or Null;
        var verified = false;
        if (response["responseGcm"] != null) {
            var counter = Tesla.responseCounter(response);
            if (_responseSeen && counter <= _lastResponseCounter) {
                return; // replayed or duplicate reply
            }
            plaintext = Tesla.decryptResponse(session.key, session.vin, response, _requestHash);
            if (plaintext == null) {
                Log.write("reply did not decrypt");
                return; // e.g. a late reply to an earlier attempt
            }
            _responseSeen = true;
            _lastResponseCounter = counter;
            verified = true;
            if (_car["signsReplies"] != true) {
                _car["signsReplies"] = true;
                KeyStore.updateCar(_carIndex, "signsReplies", true);
            }
        } else if (_car["signsReplies"] == true || _sessionFromCache) {
            // Unsigned "done" could come from anything nearby: this car signs its replies, or
            // nothing on this connection proved it is the car. Wait for a signed reply.
            Log.write("ignored unsigned reply");
            return;
        }

        var result = Tesla.parseFromVcsec(plaintext);
        Log.bytes("vcsec plaintext", plaintext);
        Log.write("vcsec result " + result);
        if (result["malformed"] != null) {
            return;
        }
        if (result["nominalError"] != null) {
            finish(false, Messages.nominalError(result["nominalError"] as Number), null);
            return;
        }
        var operation = result["operationStatus"];
        if (operation == null) {
            // Cars before firmware 2024.38 ignore FLAG_ENCRYPT_RESPONSE and reply in plaintext.
            var detail = Messages.doneDetail(_op);
            if (!verified) {
                var note = "Car reply was not signed (older car software)";
                detail = detail == null ? note : detail + "\n" + note;
            }
            finish(true, Messages.doneText(_op), detail);
        } else if (operation == Tesla.OPERATION_WAIT) {
            retryOrFail("Car busy", RETRY_DELAY_MS);
        } else if (operation == Tesla.OPERATION_ERROR && result["signedInfo"] == null) {
            finish(false, "Car refused command", null);
        }
        // Other command statuses are interim; VCSEC follows up with a final message.
    }

    // Status replies are unauthenticated: Tesla's protocol serves them without a session.
    private function handleStatus(message as ByteArray) as Void {
        var response = Tesla.parseRoutable(message);
        if (response == null || !fromCar(response)) {
            return;
        }
        var fault = response["fault"] as Number;
        if (fault != 0) {
            if (isTemporaryFault(fault)) {
                retryOrFail(Messages.fault(fault), RETRY_DELAY_MS);
            } else {
                finish(false, Messages.fault(fault), null);
            }
            return;
        }
        if (response["operationStatus"] == Tesla.OPERATION_WAIT) {
            retryOrFail("Car busy", RETRY_DELAY_MS);
            return;
        }
        var result = Tesla.parseFromVcsec(response["payload"] as ByteArray or Null);
        var vehicleStatus = result["vehicleStatus"] as Dictionary or Null;
        if (vehicleStatus != null) {
            finish(true, Messages.lockState(vehicleStatus["lockState"] as Number), Messages.statusDetail(vehicleStatus));
        } else if (result["nominalError"] != null) {
            finish(false, Messages.nominalError(result["nominalError"] as Number), null);
        }
    }

    // Replies to the add-key request may arrive as a bare FromVCSECMessage or
    // wrapped in a RoutableMessage; the two have disjoint field numbers.
    private function handlePairProgress(message as ByteArray) as Void {
        var payload = message;
        var fields = Proto.decode(message);
        if (fields != null && (fields.hasKey(6) || fields.hasKey(7) || fields.hasKey(10))) {
            var response = Tesla.parseRoutable(message);
            if (response == null || !fromCar(response)) {
                return;
            }
            payload = response["payload"] as ByteArray or Null;
            if (payload == null) {
                return;
            }
        }
        var result = Tesla.parseFromVcsec(payload);
        Log.write("pair progress " + result);
        var whitelistInfo = result["whitelistInfo"];
        if (result["operationStatus"] == Tesla.OPERATION_WAIT) {
            status("Tap key card on the console, then confirm on the car screen");
        } else if (whitelistInfo != null) {
            if (whitelistInfo == 0 || whitelistInfo == Messages.WHITELIST_ALREADY_ADDED) {
                startHandshake(PHASE_PAIR_VERIFY);
            } else {
                finish(false, "Pairing failed", Messages.whitelist(whitelistInfo as Number));
            }
        }
    }

    // ---- Helpers ------------------------------------------------------------

    private function deriveKey(vehicleKey as ByteArray) as ByteArray or Null {
        var cal = KeyStore.calibration();
        if (cal == null) {
            return null;
        }
        try {
            return Ecc.deriveKey(KeyStore.watchPrivateKey(), vehicleKey, cal);
        } catch (e) {
            return null;
        }
    }

    private function logIgnored(response as Dictionary or Null) as Void {
        if (response == null) {
            Log.write("ignored: not a RoutableMessage");
        } else {
            Log.bytes("ignored: from domain " + response["fromDomain"] + ", to", response["toAddress"] as ByteArray or Null);
            Log.bytes("  our routing address", _routingAddress);
        }
    }

    // A Session from the car's cached state, if any; the handshake is skipped then. A cache the
    // car no longer accepts is answered with fresh session info, which resyncs and retries.
    private function useCachedSession() as Boolean {
        var vehicleKey = _car["vehicleKey"] as String or Null;
        var key = vehicleKey != null ? deriveKey(Bytes.fromHex(vehicleKey)) : null;
        var session = key != null
            ? sessionFromCache(_car["vin"] as String, key, KeyStore.watchPublicKey(), _car["session"])
            : null;
        if (session == null) {
            return false;
        }
        session.lifetime = commandLifetime();
        _session = session;
        _sessionFromCache = true;
        Log.write("using cached session counter=" + session.counter);
        return true;
    }

    private function forgetSession() as Void {
        _session = null;
        _car["session"] = null;
        KeyStore.updateCar(_carIndex, "session", null);
    }

    private function saveSession() as Void {
        if (_session != null) {
            var cache = (_session as Session).toCache();
            _car["session"] = cache;
            KeyStore.updateCar(_carIndex, "session", cache);
        }
    }

    // Whether `message` carries the start of this connection's routing address, which every
    // reply to it begins with.
    private function mentionsUs(message as ByteArray) as Boolean {
        var prefix = _routingAddress.slice(0, 6);
        for (var i = 0; i + prefix.size() <= message.size(); i++) {
            if (Bytes.equal(message.slice(i, i + prefix.size()), prefix)) {
                return true;
            }
        }
        return false;
    }

    // Lock, unlock, drive and status may run twice safely; trunk and frunk toggle, pairing
    // waits for a card. Reconnects for a new attempt; returns false when none is left.
    private function reconnect(reason as String) as Boolean {
        var repeatable = _op == OP_UNLOCK || _op == OP_LOCK || _op == OP_DRIVE || _op == OP_STATUS;
        if (!repeatable || _attempt >= MAX_ATTEMPTS || _phase == PHASE_CONNECTING) {
            return false;
        }
        _attempt++;
        Log.write("reconnecting, attempt " + _attempt + " after: " + reason);
        saveSession();
        _session = null;
        _retries = 0;
        _routingAddress = randomBytes(16);
        _phase = PHASE_CONNECTING;
        status("Retrying (" + _attempt + "/" + MAX_ATTEMPTS + ")");
        arm(CONNECT_TIMEOUT_MS);
        _link.setFastWrites(_fastWrites);
        _link.connect(Tesla.localName(_car["vin"] as String), self);
        return true;
    }

    // Accepts only replies from the car's security domain addressed to this connection.
    private function fromCar(response as Dictionary) as Boolean {
        var to = response["toAddress"] as ByteArray or Null;
        return to != null && Bytes.equal(to, _routingAddress)
            && response["fromDomain"] == Tesla.DOMAIN_VEHICLE_SECURITY;
    }

    // Faults Tesla's client retries (pkg/protocol/error.go, retriableErrors).
    private function isTemporaryFault(fault as Number) as Boolean {
        return fault == 1 || fault == 2 || fault == 5 || fault == 6 || fault == 11
            || fault == 15 || fault == 17 || fault == 20;
    }

    private function isClosureOp() as Boolean {
        return _op == OP_TRUNK || _op == OP_FRUNK;
    }

    // Trunk moves toggle, so a retry after TIMEOUT or INTERNAL (the car may have
    // acted) could close what was just opened.
    private function mayHaveMovedClosure(fault as Number) as Boolean {
        return isClosureOp() && (fault == 2 || fault == 11);
    }

    private function commandPayload() as ByteArray {
        switch (_op) {
            case OP_LOCK: return Tesla.rkeAction(Tesla.RKE_LOCK);
            case OP_TRUNK: return Tesla.closureMove(Tesla.CLOSURE_REAR_TRUNK);
            case OP_FRUNK: return Tesla.closureMove(Tesla.CLOSURE_FRONT_TRUNK);
            case OP_DRIVE: return Tesla.rkeAction(Tesla.RKE_REMOTE_DRIVE);
            default: return Tesla.rkeAction(Tesla.RKE_UNLOCK);
        }
    }

    private function transmit(message as ByteArray, timeoutMs as Number) as Void {
        Log.bytes("tx phase=" + _phase, message);
        _replyTimeoutMs = timeoutMs;
        arm(SEND_TIMEOUT_MS + timeoutMs);
        if (!_link.send(message)) {
            finish(false, "Bluetooth error", "Could not send to car");
        }
    }

    private function arm(timeoutMs as Number) as Void {
        _timer.stop();
        _timer.start(method(:onTimeout), timeoutMs, false);
    }

    private function status(text as String) as Void {
        if (_listener != null) {
            (_listener as OperationListener).onStatus(text);
        }
    }

    private function finish(success as Boolean, title as String, detail as String or Null) as Void {
        Log.write("finish success=" + success + " title=" + title + " detail=" + detail);
        // The counter only moves forward: keep the last one used, whatever the outcome.
        saveSession();
        _timer.stop();
        _phase = PHASE_IDLE;
        _session = null;
        _link.disconnect();
        var listener = _listener;
        _listener = null;
        if (listener != null) {
            listener.onFinished(success, title, detail);
        }
    }
}

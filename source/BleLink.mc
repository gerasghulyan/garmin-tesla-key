import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Timer;

// BLE transport to a Tesla's VCSEC GATT service. Messages are framed with a
// 2-byte big-endian length and written in chunks that fit Connect IQ's 20-byte
// (default ATT MTU) write limit, one write-with-response at a time.
class BleLink extends BluetoothLowEnergy.BleDelegate {

    const CHUNK_SIZE = 20;
    const MAX_MESSAGE_SIZE = 1024;
    const RX_CHUNK_TIMEOUT_MS = 1000;
    // How long to look for the car's advertised name before falling back to devices that
    // advertise like a Tesla (see isTeslaCandidate): Connect IQ may not deliver the scan
    // response that carries the name, as Tesla's own client gets it by scanning actively.
    const NAME_WAIT_MS = 4000;
    // For a car already paired: its key is pinned, so connecting to the strongest Tesla-like
    // device at once is safe (a wrong car fails the handshake check).
    const QUICK_NAME_WAIT_MS = 800;
    const APPLE_COMPANY_ID = 0x004C;
    // Write-without-response chunks go out this far apart when the system doesn't confirm them.
    const FAST_WRITE_GAP_MS = 120;
    // A busy radio refuses a write; the same chunk is tried again this often after this delay.
    const WRITE_RETRY_DELAY_MS = 60;
    const MAX_WRITE_RETRIES = 10;

    private var _serviceUuid as BluetoothLowEnergy.Uuid;
    private var _txUuid as BluetoothLowEnergy.Uuid;
    private var _rxUuid as BluetoothLowEnergy.Uuid;

    enum ProfileState {
        PROFILE_NONE,
        PROFILE_PENDING,
        PROFILE_REGISTERED
    }

    private var _profileState as ProfileState = PROFILE_NONE;
    private var _listener as KeyController or Null;
    private var _targetName as String or Null;
    private var _scanning as Boolean = false;
    private var _device as BluetoothLowEnergy.Device or Null;
    private var _tx as BluetoothLowEnergy.Characteristic or Null;
    private var _ready as Boolean = false;
    private var _usingIndications as Boolean = false;
    private var _preferIndications as Boolean = false;
    private var _nameWaitMs as Number = NAME_WAIT_MS;
    private var _queue as Array<ByteArray> = [] as Array<ByteArray>;
    private var _writing as Boolean = false;
    private var _rxBuffer as ByteArray = []b;
    private var _lastReceive as Number = 0;
    private var _sendStarted as Number = 0;
    private var _fastWrites as Boolean = false;
    private var _writeRetries as Number = 0;
    private var _chunksSent as Number = 0;
    private var _candidates as Array<Array> = [] as Array<Array>;
    private var _scanTimer as Timer.Timer = new Timer.Timer();
    private var _observer as Method or Null;

    function initialize() {
        BleDelegate.initialize();
        _serviceUuid = BluetoothLowEnergy.stringToUuid("00000211-b2d1-43f0-9b88-960cebf8b91e");
        _txUuid = BluetoothLowEnergy.stringToUuid("00000212-b2d1-43f0-9b88-960cebf8b91e");
        _rxUuid = BluetoothLowEnergy.stringToUuid("00000213-b2d1-43f0-9b88-960cebf8b91e");
    }

    function registerProfile() as Void {
        if (_profileState != PROFILE_NONE) {
            return;
        }
        try {
            BluetoothLowEnergy.registerProfile({
                :uuid => _serviceUuid,
                :characteristics => [
                    {:uuid => _txUuid},
                    {:uuid => _rxUuid, :descriptors => [BluetoothLowEnergy.cccdUuid()]}
                ]
            });
            _profileState = PROFILE_PENDING;
        } catch (e) {
            _profileState = PROFILE_NONE;
        }
    }

    // Scanning starts once the GATT profile is registered (see onProfileRegister).
    // Notifications deliver several chunks per connection interval, indications one; Tesla's
    // client uses indications. `indications` chooses which to subscribe with first.
    function setPreferIndications(indications as Boolean) as Void {
        _preferIndications = indications;
    }

    function usingIndications() as Boolean {
        return _usingIndications;
    }

    function setQuickDiscovery(quick as Boolean) as Void {
        _nameWaitMs = quick ? QUICK_NAME_WAIT_MS : NAME_WAIT_MS;
    }

    function connect(localName as String, listener as KeyController) as Void {
        disconnect();
        _listener = listener;
        _targetName = localName;
        registerProfile();
        if (_profileState == PROFILE_REGISTERED) {
            startScan();
        } else if (_profileState == PROFILE_NONE) {
            fail("Bluetooth unavailable");
        }
    }

    function disconnect() as Void {
        _listener = null;
        _targetName = null;
        _candidates = [] as Array<Array>;
        _scanTimer.stop();
        _ready = false;
        _tx = null;
        _queue = [] as Array<ByteArray>;
        _writing = false;
        _writeRetries = 0;
        _rxBuffer = []b;
        _usingIndications = _preferIndications;
        if (_scanning) {
            _scanning = false;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        }
        if (_device != null) {
            var device = _device;
            _device = null;
            try {
                BluetoothLowEnergy.unpairDevice(device);
            } catch (e) {
            }
        }
    }

    // Write without response: much faster on Connect IQ, if the car's characteristic takes it.
    function setFastWrites(fast as Boolean) as Void {
        _fastWrites = fast;
    }

    function send(message as ByteArray) as Boolean {
        if (!_ready || message.size() > MAX_MESSAGE_SIZE) {
            return false;
        }
        var framed = Bytes.concat([[(message.size() >> 8) & 0xFF, message.size() & 0xFF]b, message]);
        if (_queue.size() == 0 && !_writing) {
            _sendStarted = System.getTimer();
            _chunksSent = 0;
        }
        for (var offset = 0; offset < framed.size(); offset += CHUNK_SIZE) {
            var end = offset + CHUNK_SIZE;
            _queue.add(framed.slice(offset, end > framed.size() ? framed.size() : end));
        }
        pump();
        return true;
    }

    private function startScan() as Void {
        _scanning = true;
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        if (_targetName != null) {
            _scanTimer.start(method(:onNameWaitOver), _nameWaitMs, false);
        }
    }

    // Shows every scan result to `observer` (a method taking a ScanResult) until
    // stopObserving; used by the Bluetooth scan screen. Not while an operation runs.
    function observe(observer as Method) as Boolean {
        if (_listener != null) {
            return false;
        }
        registerProfile();
        _observer = observer;
        _scanning = true;
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
        return true;
    }

    function stopObserving() as Void {
        if (_observer != null) {
            _observer = null;
            _scanning = false;
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        }
    }

    // The name never showed: connect to the strongest Tesla-like device, if any yet.
    function onNameWaitOver() as Void {
        if (!_scanning || _targetName == null) {
            return;
        }
        if (_candidates.size() == 0) {
            _scanTimer.start(method(:onNameWaitOver), 1000, false);
            return;
        }
        _scanning = false;
        BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
        Log.write("name not seen; trying " + _candidates.size() + " candidates");
        connectNextCandidate();
    }

    // Pairs with the strongest remaining candidate.
    private function connectNextCandidate() as Void {
        while (_candidates.size() > 0) {
            var best = 0;
            for (var i = 1; i < _candidates.size(); i++) {
                if ((_candidates[i][1] as Number) > (_candidates[best][1] as Number)) {
                    best = i;
                }
            }
            var scan = _candidates[best][0] as BluetoothLowEnergy.ScanResult;
            _candidates.remove(_candidates[best]);
            if (pair(scan)) {
                return;
            }
        }
        fail("Car not found");
    }

    private function pair(scan as BluetoothLowEnergy.ScanResult) as Boolean {
        try {
            _device = BluetoothLowEnergy.pairDevice(scan);
        } catch (e) {
            _device = null;
        }
        return _device != null;
    }

    // Whether an advertisement looks like a Tesla's: it lists the vehicle key service, or
    // carries an iBeacon frame (Apple manufacturer data starting 0x02 0x15), which Teslas
    // broadcast and phones and watches rarely do. Connecting then checks for the service.
    function isTeslaCandidate(scan as BluetoothLowEnergy.ScanResult) as Boolean {
        var uuids = scan.getServiceUuids();
        for (var uuid = uuids.next(); uuid != null; uuid = uuids.next()) {
            if (_serviceUuid.equals(uuid)) {
                return true;
            }
        }
        var data = scan.getManufacturerSpecificData(APPLE_COMPANY_ID);
        return data != null && data.size() >= 2 && data[0] == 0x02 && data[1] == 0x15;
    }

    private function remember(scan as BluetoothLowEnergy.ScanResult) as Void {
        for (var i = 0; i < _candidates.size(); i++) {
            if ((_candidates[i][0] as BluetoothLowEnergy.ScanResult).isSameDevice(scan)) {
                _candidates[i] = [scan, scan.getRssi()];
                return;
            }
        }
        _candidates.add([scan, scan.getRssi()]);
    }

    private function pump() as Void {
        if (_writing || _queue.size() == 0 || _tx == null) {
            return;
        }
        var chunk = _queue[0];
        _queue = _queue.slice(1, null);
        _writing = true;
        try {
            _tx.requestWrite(chunk, {:writeType => _fastWrites
                ? BluetoothLowEnergy.WRITE_TYPE_DEFAULT : BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE});
        } catch (e) {
            _writing = false;
            if (_writeRetries < MAX_WRITE_RETRIES) {
                _writeRetries++;
                Log.write("write refused, retry " + _writeRetries);
                _queue = Bytes.prepend(_queue, chunk);
                _scanTimer.stop();
                _scanTimer.start(method(:onWriteRetry), WRITE_RETRY_DELAY_MS, false);
                return;
            }
            fail("Bluetooth write failed");
            return;
        }
        _writeRetries = 0;
        if (_fastWrites) {
            // Scanning is over while writing, so its timer paces unconfirmed writes.
            _scanTimer.stop();
            _scanTimer.start(method(:onWriteGap), FAST_WRITE_GAP_MS, false);
        }
    }

    function onWriteRetry() as Void {
        if (_listener != null) {
            pump();
        }
    }

    function onWriteGap() as Void {
        if (_writing && _listener != null) {
            writeDone();
        }
    }

    private function writeDone() as Void {
        _scanTimer.stop();
        _writing = false;
        _chunksSent++;
        if (_queue.size() == 0) {
            Log.write("sent " + _chunksSent + " chunks in " + (System.getTimer() - _sendStarted) + " ms"
                + (_fastWrites ? " (fast)" : ""));
            (_listener as KeyController).onLinkSent();
            return;
        }
        pump();
    }

    private function fail(reason as String) as Void {
        Log.write("ble fail: " + reason);
        var listener = _listener;
        disconnect();
        if (listener != null) {
            listener.onLinkError(reason);
        }
    }

    // Advertised local name, falling back to parsing the raw advertisement
    // (AD types 0x08 shortened / 0x09 complete local name).
    function advertisedName(result as BluetoothLowEnergy.ScanResult) as String or Null {
        var name = result.getDeviceName();
        if (name != null) {
            return name;
        }
        var raw = result.getRawData();
        var pos = 0;
        while (pos + 1 < raw.size()) {
            var len = raw[pos];
            if (len == 0 || pos + 1 + len > raw.size()) {
                return null;
            }
            var type = raw[pos + 1];
            if (type == 0x08 || type == 0x09) {
                var chars = [] as Array<Char>;
                for (var i = pos + 2; i < pos + 1 + len; i++) {
                    chars.add(raw[i].toChar());
                }
                return StringUtil.charArrayToString(chars);
            }
            pos += len + 1;
        }
        return null;
    }

    // Routes incoming messages to listener without a live connection (tests).
    function attachListener(listener as KeyController) as Void {
        _listener = listener;
    }

    // ---- BleDelegate callbacks ---------------------------------------------

    function onProfileRegister(uuid as BluetoothLowEnergy.Uuid, status as BluetoothLowEnergy.Status) as Void {
        _profileState = (status == BluetoothLowEnergy.STATUS_SUCCESS) ? PROFILE_REGISTERED : PROFILE_NONE;
        if (_profileState == PROFILE_NONE) {
            fail("Bluetooth unavailable");
        } else if (_targetName != null && !_scanning && _device == null && _observer == null) {
            startScan();
        }
    }

    function onScanResults(results as BluetoothLowEnergy.Iterator) as Void {
        if (_observer != null) {
            for (var result = results.next(); result != null; result = results.next()) {
                (_observer as Method).invoke(result);
            }
            return;
        }
        if (!_scanning || _targetName == null) {
            return;
        }
        for (var result = results.next(); result != null; result = results.next()) {
            var scan = result as BluetoothLowEnergy.ScanResult;
            var name = advertisedName(scan);
            if (name != null && name.equals(_targetName)) {
                Log.write("scan found car by name rssi=" + scan.getRssi());
                _scanning = false;
                _scanTimer.stop();
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
                _candidates = [] as Array<Array>;
                if (!pair(scan)) {
                    fail("Could not connect to car");
                }
                return;
            }
            if (isTeslaCandidate(scan)) {
                Log.write("scan candidate name=" + name + " rssi=" + scan.getRssi());
                remember(scan);
            }
        }
    }

    function onConnectedStateChanged(device as BluetoothLowEnergy.Device, state as BluetoothLowEnergy.ConnectionState) as Void {
        if (_device == null || _listener == null) {
            return;
        }
        Log.write("ble state=" + state + " tx=" + (_tx != null));
        if (state != BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            // Before the link is up this may be a late event from a previous
            // connection; the controller's connect timeout covers real failures.
            if (_tx != null && device == _device) {
                fail("Car disconnected");
            }
            return;
        }
        if (device != _device) {
            Log.write("ignored connect event from another device");
            return;
        }
        var service = device.getService(_serviceUuid);
        var tx = service != null ? service.getCharacteristic(_txUuid) : null;
        var rx = service != null ? service.getCharacteristic(_rxUuid) : null;
        var cccd = rx != null ? rx.getDescriptor(BluetoothLowEnergy.cccdUuid()) : null;
        Log.write("services: key service=" + (service != null) + " tx=" + (tx != null) + " cccd=" + (cccd != null));
        if (tx == null || cccd == null) {
            if (_candidates.size() > 0) {
                // A fallback candidate that isn't a Tesla key service: try the next one.
                var wrong = _device;
                _device = null;
                try {
                    BluetoothLowEnergy.unpairDevice(wrong);
                } catch (e) {
                }
                connectNextCandidate();
            } else {
                fail("Car key service not found");
            }
            return;
        }
        _tx = tx;
        enableUpdates(cccd);
    }

    // Subscribes with the preferred kind of update, and the other if the car rejects it.
    private function enableUpdates(cccd as BluetoothLowEnergy.Descriptor) as Void {
        try {
            cccd.requestWrite(_usingIndications ? [0x02, 0x00]b : [0x01, 0x00]b);
        } catch (e) {
            fail("Could not subscribe to car");
        }
    }

    function onDescriptorWrite(descriptor as BluetoothLowEnergy.Descriptor, status as BluetoothLowEnergy.Status) as Void {
        Log.write("cccd write status=" + status + " indications=" + _usingIndications);
        if (_listener == null) {
            return;
        }
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            _ready = true;
            (_listener as KeyController).onLinkReady();
        } else if (_usingIndications == _preferIndications) {
            _usingIndications = !_usingIndications;
            enableUpdates(descriptor);
        } else {
            fail("Could not subscribe to car");
        }
    }

    function onCharacteristicWrite(characteristic as BluetoothLowEnergy.Characteristic, status as BluetoothLowEnergy.Status) as Void {
        // Fast writes are paced by onWriteGap: a late callback here would complete the wrong chunk.
        if (!_writing || _listener == null || _fastWrites) {
            return;
        }
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            _writing = false;
            Log.write("write status=" + status);
            fail("Bluetooth write failed");
            return;
        }
        writeDone();
    }

    function onCharacteristicChanged(characteristic as BluetoothLowEnergy.Characteristic, value as ByteArray) as Void {
        receive(value);
    }

    // Reassembles length-prefixed messages. Like Tesla's client, a partial
    // message is discarded if the next chunk arrives more than a second later,
    // so one lost chunk cannot desynchronise the rest of the connection.
    function receive(value as ByteArray) as Void {
        if (_listener == null) {
            return;
        }
        var now = System.getTimer();
        Log.bytes("chunk", value);
        if (now - _lastReceive > RX_CHUNK_TIMEOUT_MS) {
            _rxBuffer = []b;
        }
        _lastReceive = now;
        _rxBuffer.addAll(value);
        // The listener may finish the operation (and disconnect) while handling a message.
        while (_listener != null && _rxBuffer.size() >= 2) {
            var length = (_rxBuffer[0] << 8) | _rxBuffer[1];
            if (length > MAX_MESSAGE_SIZE) {
                _rxBuffer = []b;
                return;
            }
            if (_rxBuffer.size() < 2 + length) {
                return;
            }
            var message = _rxBuffer.slice(2, 2 + length);
            _rxBuffer = _rxBuffer.slice(2 + length, null);
            (_listener as KeyController).onLinkMessage(message);
        }
    }
}


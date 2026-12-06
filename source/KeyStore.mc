import Toybox.Application;
import Toybox.Lang;

// Persistent state on the watch: the watch's own key pair, the ECDH byte-layout
// calibration and the list of cars. Values are stored as hex strings because
// Application.Storage does not accept ByteArrays.
module KeyStore {

    const KEY_CALIBRATION = "calibration";
    const KEY_PRIVATE = "watchPrivate";
    const KEY_PUBLIC = "watchPublic";
    const KEY_CARS = "cars";
    const KEY_DEFAULT_CAR = "defaultCar";
    const KEY_WRITE_MODE = "writeMode";

    // "fast" once the car answered write-without-response chunks, "safe" once it didn't;
    // null until tried.
    function writeMode() as String or Null {
        var mode = Storage.getValue(KEY_WRITE_MODE);
        return (mode instanceof String) ? mode : null;
    }

    function setWriteMode(mode as String) as Void {
        Storage.setValue(KEY_WRITE_MODE, mode);
    }

    const KEY_RX_MODE = "rxMode";

    // "notify" once the car's replies came as notifications, "indicate" once they didn't;
    // null until tried.
    function rxMode() as String or Null {
        var mode = Storage.getValue(KEY_RX_MODE);
        return (mode instanceof String) ? mode : null;
    }

    function setRxMode(mode as String) as Void {
        Storage.setValue(KEY_RX_MODE, mode);
    }

    // Returns the device calibration, computing and caching it on first use.
    // Returns null if this watch cannot reproduce Tesla's ECDH test vector.
    function calibration() as Dictionary or Null {
        var cached = Storage.getValue(KEY_CALIBRATION);
        if (cached instanceof Dictionary) {
            return cached;
        }
        var result = Ecc.calibrate();
        if (result != null) {
            Storage.setValue(KEY_CALIBRATION, result);
        }
        return result;
    }

    function hasWatchKey() as Boolean {
        return Storage.getValue(KEY_PRIVATE) != null;
    }

    // Creates the watch key pair if it does not exist yet. Returns false if the
    // device cannot generate a usable key.
    function ensureWatchKey() as Boolean {
        if (hasWatchKey()) {
            return true;
        }
        var cal = calibration();
        if (cal == null) {
            return false;
        }
        var generated = Ecc.generate(cal["layout"] as Number);
        var privateBytes = generated["private"] as ByteArray;
        var publicPoint = generated["public"] as ByteArray;
        if (!reloadsTo(privateBytes, publicPoint, cal)) {
            return false;
        }
        Storage.setValue(KEY_PRIVATE, Bytes.toHex(privateBytes));
        Storage.setValue(KEY_PUBLIC, Bytes.toHex(publicPoint));
        return true;
    }

    // The private key must survive a storage round trip and reproduce the same
    // public key, otherwise the car would be paired with a key we cannot use.
    function reloadsTo(privateBytes as ByteArray, publicPoint as ByteArray, cal as Dictionary) as Boolean {
        try {
            var raw = Ecc.loadKeyPair(privateBytes).getPublicKey().getBytes();
            return raw != null && Bytes.equal(Ecc.fromDevicePublic(raw, cal["layout"] as Number), publicPoint);
        } catch (e) {
            return false;
        }
    }

    function watchPrivateKey() as ByteArray {
        return Bytes.fromHex(Storage.getValue(KEY_PRIVATE) as String);
    }

    function watchPublicKey() as ByteArray {
        return Bytes.fromHex(Storage.getValue(KEY_PUBLIC) as String);
    }

    // ---- Cars ---------------------------------------------------------------
    // Each car: {"name" => String, "vin" => String, "role" => Number,
    //            "vehicleKey" => hex String or null (pinned after first handshake)}

    function cars() as Array<Dictionary> {
        var stored = Storage.getValue(KEY_CARS);
        return (stored instanceof Array) ? stored as Array<Dictionary> : [] as Array<Dictionary>;
    }

    function saveCars(list as Array<Dictionary>) as Void {
        Storage.setValue(KEY_CARS, list);
    }

    function carCount() as Number {
        return cars().size();
    }

    function findCar(vin as String) as Number {
        var list = cars();
        for (var i = 0; i < list.size(); i++) {
            if ((list[i]["vin"] as String).equals(vin)) {
                return i;
            }
        }
        return -1;
    }

    // Adds a car or replaces the entry with the same VIN, keeping its pinned
    // vehicle key. Returns its index.
    function putCar(car as Dictionary) as Number {
        var list = cars();
        var index = findCar(car["vin"] as String);
        if (index >= 0) {
            if (car["vehicleKey"] == null) {
                car["vehicleKey"] = list[index]["vehicleKey"];
            }
            list[index] = car;
        } else {
            list.add(car);
            index = list.size() - 1;
        }
        saveCars(list);
        return index;
    }

    function updateCar(index as Number, key as String, value as Object or Null) as Void {
        var list = cars();
        if (index < 0 || index >= list.size()) {
            return;
        }
        list[index][key] = value;
        saveCars(list);
    }

    function removeCar(index as Number) as Void {
        var list = cars();
        if (index < 0 || index >= list.size()) {
            return;
        }
        list.remove(list[index]);
        saveCars(list);
        var def = defaultCar();
        if (def == index) {
            Storage.setValue(KEY_DEFAULT_CAR, 0);
        } else if (def > index) {
            Storage.setValue(KEY_DEFAULT_CAR, def - 1);
        }
    }

    function getCar(index as Number) as Dictionary or Null {
        var list = cars();
        return (index >= 0 && index < list.size()) ? list[index] : null;
    }

    function defaultCar() as Number {
        var value = Storage.getValue(KEY_DEFAULT_CAR);
        var count = carCount();
        if (!(value instanceof Number) || value < 0 || value >= count) {
            return 0;
        }
        return value;
    }

    function setDefaultCar(index as Number) as Void {
        Storage.setValue(KEY_DEFAULT_CAR, index);
    }

    function carLabel(car as Dictionary) as String {
        var vin = car["vin"] as String;
        return (car["name"] as String) + " " + vin.substring(vin.length() - 4, vin.length());
    }
}

import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Authenticated session with one vehicle domain, established by a SessionInfo
// handshake. Lives only for the duration of one BLE connection.
class Session {
    var vin as String;
    var key as ByteArray;
    var publicKey as ByteArray;
    var epoch as ByteArray;
    var counter as Number;
    var lifetime as Number = Tesla.COMMAND_LIFETIME_SECONDS;
    // Restored from a cache: its clock comes from the watch's wall clock, not the car, so the
    // first verified session info from the car replaces it whatever its clock says.
    var fromCache as Boolean = false;
    private var _clockTime as Number;
    private var _receivedAt as Number;

    function initialize(vin as String, key as ByteArray, publicKey as ByteArray, info as Dictionary) {
        self.vin = vin;
        self.key = key;
        self.publicKey = publicKey;
        epoch = info["epoch"] as ByteArray;
        counter = info["counter"] as Number;
        _clockTime = info["clockTime"] as Number;
        _receivedAt = System.getTimer();
    }

    // Applies newer session state from the vehicle. The counter never moves
    // backwards within an epoch (protocol.md, "Recovering from synchronization errors").
    function update(info as Dictionary) as Void {
        var newEpoch = info["epoch"] as ByteArray;
        var newClock = info["clockTime"] as Number;
        var sameEpoch = Bytes.equal(newEpoch, epoch);
        if (sameEpoch && newClock < _clockTime && !fromCache) {
            return;
        }
        fromCache = false;
        if (!sameEpoch || (info["counter"] as Number) > counter) {
            counter = info["counter"] as Number;
        }
        epoch = newEpoch;
        _clockTime = newClock;
        _receivedAt = System.getTimer();
    }

    // What KeyStore keeps between operations: Tesla's protocol allows reusing a session
    // ("Caching session state"); the vehicle clock is kept as an offset from the wall clock.
    function toCache() as Dictionary {
        return {
            "epoch" => Bytes.toHex(epoch),
            "counter" => counter,
            "clockOffset" => vehicleTime() - Time.now().value()
        };
    }

    function nextCounter() as Number {
        counter++;
        return counter;
    }

    function vehicleTime() as Number {
        return _clockTime + (System.getTimer() - _receivedAt) / 1000;
    }

    function expiresAt() as Number {
        return vehicleTime() + lifetime;
    }
}

// A Session from `toCache` data, or null when the data is unusable.
function sessionFromCache(vin as String, key as ByteArray, publicKey as ByteArray, cache as Object or Null) as Session or Null {
    if (!(cache instanceof Dictionary) || !(cache["epoch"] instanceof String)
            || !(cache["counter"] instanceof Number) || !(cache["clockOffset"] instanceof Number)) {
        return null;
    }
    var session = new Session(vin, key, publicKey, {
        "epoch" => Bytes.fromHex(cache["epoch"] as String),
        "counter" => cache["counter"],
        "clockTime" => Time.now().value() + (cache["clockOffset"] as Number)
    });
    session.fromCache = true;
    return session;
}

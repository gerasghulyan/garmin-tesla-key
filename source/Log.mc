import Toybox.Lang;
import Toybox.System;

// Diagnostic log. A side-loaded app's System.println output goes to GARMIN/APPS/LOGS/<APP>.TXT
// when that file exists on the watch, and nowhere otherwise. Never log key material: only
// public keys and protocol messages, which are encrypted or public.
module Log {

    const MAX_HEX_BYTES = 120;

    function write(text as String) as Void {
        System.println(System.getTimer() + " " + text);
    }

    function bytes(label as String, data as ByteArray or Null) as Void {
        if (data == null) {
            write(label + " null");
            return;
        }
        var shown = data.size() > MAX_HEX_BYTES ? data.slice(0, MAX_HEX_BYTES) : data;
        write(label + " " + data.size() + "B " + Bytes.toHex(shown) + (data.size() > MAX_HEX_BYTES ? "..." : ""));
    }
}

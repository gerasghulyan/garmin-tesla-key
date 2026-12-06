import Toybox.Lang;
import Toybox.StringUtil;

module Bytes {

    function concat(parts as Array<ByteArray>) as ByteArray {
        var out = []b;
        for (var i = 0; i < parts.size(); i++) {
            out.addAll(parts[i]);
        }
        return out;
    }

    // A new array: `first`, then the items of `items`.
    function prepend(items as Array<ByteArray>, first as ByteArray) as Array<ByteArray> {
        var out = [first] as Array<ByteArray>;
        out.addAll(items);
        return out;
    }

    function u32be(value as Number or Long) as ByteArray {
        var n = value.toLong() & 0xFFFFFFFFl;
        var out = new [4]b;
        out[0] = ((n >> 24) & 0xFF).toNumber();
        out[1] = ((n >> 16) & 0xFF).toNumber();
        out[2] = ((n >> 8) & 0xFF).toNumber();
        out[3] = (n & 0xFF).toNumber();
        return out;
    }

    function u32le(value as Number or Long) as ByteArray {
        return reverse(u32be(value));
    }

    function readU32le(data as ByteArray, offset as Number) as Long {
        return (data[offset].toLong()
            | (data[offset + 1].toLong() << 8)
            | (data[offset + 2].toLong() << 16)
            | (data[offset + 3].toLong() << 24)) & 0xFFFFFFFFl;
    }

    function reverse(data as ByteArray) as ByteArray {
        var n = data.size();
        var out = new [n]b;
        for (var i = 0; i < n; i++) {
            out[i] = data[n - 1 - i];
        }
        return out;
    }

    function xor(a as ByteArray, b as ByteArray) as ByteArray {
        var out = new [a.size()]b;
        for (var i = 0; i < a.size(); i++) {
            out[i] = a[i] ^ b[i];
        }
        return out;
    }

    function equal(a as ByteArray or Null, b as ByteArray or Null) as Boolean {
        if (a == null || b == null || a.size() != b.size()) {
            return false;
        }
        var diff = 0;
        for (var i = 0; i < a.size(); i++) {
            diff |= a[i] ^ b[i];
        }
        return diff == 0;
    }

    function toHex(data as ByteArray) as String {
        return StringUtil.convertEncodedString(data, {
            :fromRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY,
            :toRepresentation => StringUtil.REPRESENTATION_STRING_HEX
        }) as String;
    }

    function fromHex(hex as String) as ByteArray {
        return StringUtil.convertEncodedString(hex, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_HEX,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
    }

    function fromString(text as String) as ByteArray {
        return StringUtil.convertEncodedString(text, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_PLAIN_TEXT,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
    }
}

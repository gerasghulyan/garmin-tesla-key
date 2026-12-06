import Toybox.Lang;

// Minimal protobuf wire-format encoder/decoder covering the field types Tesla's
// vehicle-command protocol uses (varint, length-delimited, fixed32).
module Proto {

    const WIRE_VARINT = 0;
    const WIRE_FIXED64 = 1;
    const WIRE_BYTES = 2;
    const WIRE_FIXED32 = 5;

    function varint(value as Number or Long) as ByteArray {
        var n = value.toLong();
        if (n < 0) {
            n = n & 0xFFFFFFFFl;
        }
        var out = []b;
        while (true) {
            var b = (n & 0x7F).toNumber();
            n = n >> 7;
            if (n == 0) {
                out.add(b);
                return out;
            }
            out.add(b | 0x80);
        }
        return out;
    }

    function tag(field as Number, wire as Number) as ByteArray {
        return varint((field << 3) | wire);
    }

    function fieldVarint(field as Number, value as Number or Long) as ByteArray {
        return Bytes.concat([tag(field, WIRE_VARINT), varint(value)]);
    }

    function fieldBytes(field as Number, data as ByteArray) as ByteArray {
        return Bytes.concat([tag(field, WIRE_BYTES), varint(data.size()), data]);
    }

    function fieldFixed32(field as Number, value as Number or Long) as ByteArray {
        return Bytes.concat([tag(field, WIRE_FIXED32), Bytes.u32le(value)]);
    }

    // Decodes one message level into {fieldNumber => value}. Varint and fixed32
    // values become Numbers, length-delimited values stay ByteArrays (parse them
    // again to descend into nested messages). Repeated fields keep the last value.
    // Returns null on malformed input.
    function decode(data as ByteArray or Null) as Dictionary<Number, Number or ByteArray> or Null {
        if (data == null) {
            return null;
        }
        var fields = {} as Dictionary<Number, Number or ByteArray>;
        var pos = 0;
        var size = data.size();
        while (pos < size) {
            var key = readVarint(data, pos);
            if (key == null) {
                return null;
            }
            pos = key[1];
            var field = (key[0] >> 3).toNumber();
            var wire = (key[0] & 0x07).toNumber();
            if (wire == WIRE_VARINT) {
                var v = readVarint(data, pos);
                if (v == null) {
                    return null;
                }
                fields[field] = (v[0] as Long).toNumber();
                pos = v[1];
            } else if (wire == WIRE_BYTES) {
                var len = readVarint(data, pos);
                if (len == null) {
                    return null;
                }
                var start = len[1];
                var end = start + (len[0] as Long).toNumber();
                if (end > size || end < start) {
                    return null;
                }
                fields[field] = data.slice(start, end);
                pos = end;
            } else if (wire == WIRE_FIXED32) {
                if (pos + 4 > size) {
                    return null;
                }
                fields[field] = Bytes.readU32le(data, pos).toNumber();
                pos += 4;
            } else if (wire == WIRE_FIXED64) {
                if (pos + 8 > size) {
                    return null;
                }
                fields[field] = data.slice(pos, pos + 8);
                pos += 8;
            } else {
                return null;
            }
        }
        return fields;
    }

    // Returns [value as Long, nextOffset] or null.
    function readVarint(data as ByteArray, offset as Number) as Array or Null {
        var result = 0l;
        var shift = 0;
        var pos = offset;
        while (pos < data.size() && shift < 64) {
            var b = data[pos];
            result |= (b & 0x7F).toLong() << shift;
            pos++;
            if ((b & 0x80) == 0) {
                return [result, pos];
            }
            shift += 7;
        }
        return null;
    }

    function getBytes(fields as Dictionary or Null, field as Number) as ByteArray or Null {
        if (fields == null) {
            return null;
        }
        var v = fields[field];
        return (v instanceof ByteArray) ? v : null;
    }

    function getNumber(fields as Dictionary or Null, field as Number, fallback as Number) as Number {
        if (fields == null) {
            return fallback;
        }
        var v = fields[field];
        return (v instanceof Number) ? v : fallback;
    }

    function getMessage(fields as Dictionary or Null, field as Number) as Dictionary or Null {
        return decode(getBytes(fields, field));
    }
}

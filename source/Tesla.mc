import Toybox.Lang;

// Tesla vehicle-command protocol, VCSEC (vehicle security) domain over BLE.
// Reference: github.com/teslamotors/vehicle-command, pkg/protocol/protocol.md
// and the *.proto files under pkg/protocol/protobuf.
module Tesla {

    const DOMAIN_VEHICLE_SECURITY = 2;

    // Signatures.SignatureType
    const SIGNATURE_TYPE_AES_GCM_PERSONALIZED = 5;
    const SIGNATURE_TYPE_HMAC = 6;
    const SIGNATURE_TYPE_AES_GCM_RESPONSE = 9;

    // Signatures.Tag
    const TAG_SIGNATURE_TYPE = 0;
    const TAG_DOMAIN = 1;
    const TAG_PERSONALIZATION = 2;
    const TAG_EPOCH = 3;
    const TAG_EXPIRES_AT = 4;
    const TAG_COUNTER = 5;
    const TAG_CHALLENGE = 6;
    const TAG_FLAGS = 7;
    const TAG_REQUEST_HASH = 8;
    const TAG_FAULT = 9;
    const TAG_END = 0xFF;

    const FLAG_ENCRYPT_RESPONSE = 2; // 1 << UniversalMessage.FLAG_ENCRYPT_RESPONSE

    // VCSEC.RKEAction_E
    const RKE_UNLOCK = 0;
    const RKE_LOCK = 1;
    const RKE_REMOTE_DRIVE = 20;
    const RKE_WAKE = 30;

    // VCSEC.ClosureMoveRequest fields
    const CLOSURE_REAR_TRUNK = 5;
    const CLOSURE_FRONT_TRUNK = 6;
    const CLOSURE_MOVE = 1;

    // Keys.Role
    const ROLE_OWNER = 2;
    const ROLE_DRIVER = 3;

    const KEY_FORM_FACTOR_CLOUD_KEY = 9;
    const VCSEC_SIGNATURE_TYPE_PRESENT_KEY = 2;

    // Session_Info_Status
    const SESSION_STATUS_OK = 0;
    const SESSION_STATUS_KEY_NOT_ON_WHITELIST = 1;

    // VCSEC.OperationStatus_E
    const OPERATION_OK = 0;
    const OPERATION_WAIT = 1;
    const OPERATION_ERROR = 2;

    // UniversalMessage.MessageFault_E
    const FAULT_UNKNOWN_KEY_ID = 3;

    // How long a command stays valid: Tesla's 5 s. Write-with-response sends 20-byte chunks at
    // about one per 0.75 s, so a command takes several seconds to arrive; that mode gets 20 s.
    const COMMAND_LIFETIME_SECONDS = 5;
    const SLOW_COMMAND_LIFETIME_SECONDS = 20;
    // Used instead after the car answers MESSAGEFAULT_ERROR_TIME_TO_LIVE_TOO_LONG.
    const SHORT_COMMAND_LIFETIME_SECONDS = 5;
    const FAULT_TIME_TO_LIVE_TOO_LONG = 20;

    // ---- Metadata (TLV) -----------------------------------------------------

    function tlv(tag as Number, value as ByteArray) as ByteArray {
        return Bytes.concat([[tag, value.size()]b, value]);
    }

    // ---- BLE advertisement --------------------------------------------------

    // "S" + hex(SHA1(VIN)[:8]) + "C"
    function localName(vin as String) as String {
        return "S" + Bytes.toHex(Crypto.sha1(Bytes.fromString(vin)).slice(0, 8)) + "C";
    }

    // ---- Requests -----------------------------------------------------------

    function destinationDomain(domain as Number) as ByteArray {
        return Proto.fieldVarint(1, domain);
    }

    function destinationAddress(address as ByteArray) as ByteArray {
        return Proto.fieldBytes(2, address);
    }

    function sessionInfoRequest(publicKey as ByteArray, routingAddress as ByteArray, uuid as ByteArray) as ByteArray {
        return Bytes.concat([
            Proto.fieldBytes(6, destinationDomain(DOMAIN_VEHICLE_SECURITY)),
            Proto.fieldBytes(7, destinationAddress(routingAddress)),
            Proto.fieldBytes(14, Proto.fieldBytes(1, publicKey)),
            Proto.fieldBytes(51, uuid)
        ]);
    }

    // Unauthenticated request; VCSEC answers status queries without a session.
    function plainRequest(payload as ByteArray, routingAddress as ByteArray, uuid as ByteArray) as ByteArray {
        return Bytes.concat([
            Proto.fieldBytes(6, destinationDomain(DOMAIN_VEHICLE_SECURITY)),
            Proto.fieldBytes(7, destinationAddress(routingAddress)),
            Proto.fieldBytes(10, payload),
            Proto.fieldBytes(51, uuid)
        ]);
    }

    // Builds an AES-GCM-personalized command. Returns {"message" => bytes,
    // "requestHash" => bytes} where requestHash authenticates the response.
    function encryptedRequest(session as Session, payload as ByteArray, routingAddress as ByteArray,
                              uuid as ByteArray, nonce as ByteArray) as Dictionary {
        var counter = session.nextCounter();
        var expiresAt = session.expiresAt();
        var metadata = Bytes.concat([
            tlv(TAG_SIGNATURE_TYPE, [SIGNATURE_TYPE_AES_GCM_PERSONALIZED]b),
            tlv(TAG_DOMAIN, [DOMAIN_VEHICLE_SECURITY]b),
            tlv(TAG_PERSONALIZATION, Bytes.fromString(session.vin)),
            tlv(TAG_EPOCH, session.epoch),
            tlv(TAG_EXPIRES_AT, Bytes.u32be(expiresAt)),
            tlv(TAG_COUNTER, Bytes.u32be(counter)),
            tlv(TAG_FLAGS, Bytes.u32be(FLAG_ENCRYPT_RESPONSE)),
            [TAG_END]b
        ]);
        var sealed = new Crypto.AesGcm(session.key).encrypt(nonce, payload, Crypto.sha256(metadata));
        var tag = sealed[1];

        var gcmData = Bytes.concat([
            Proto.fieldBytes(1, session.epoch),
            Proto.fieldBytes(2, nonce),
            Proto.fieldVarint(3, counter),
            Proto.fieldFixed32(4, expiresAt),
            Proto.fieldBytes(5, tag)
        ]);
        var signatureData = Bytes.concat([
            Proto.fieldBytes(1, Proto.fieldBytes(1, session.publicKey)),
            Proto.fieldBytes(5, gcmData)
        ]);
        var message = Bytes.concat([
            Proto.fieldBytes(6, destinationDomain(DOMAIN_VEHICLE_SECURITY)),
            Proto.fieldBytes(7, destinationAddress(routingAddress)),
            Proto.fieldBytes(10, sealed[0]),
            Proto.fieldBytes(13, signatureData),
            Proto.fieldBytes(51, uuid),
            Proto.fieldVarint(52, FLAG_ENCRYPT_RESPONSE)
        ]);
        return {
            "message" => message,
            "requestHash" => Bytes.concat([[SIGNATURE_TYPE_AES_GCM_PERSONALIZED]b, tag])
        };
    }

    // ---- VCSEC payloads (VCSEC.UnsignedMessage) -----------------------------
    // Oneof members are always serialized, even when their value is zero.

    function rkeAction(action as Number) as ByteArray {
        return Proto.fieldVarint(2, action);
    }

    function closureMove(closureField as Number) as ByteArray {
        return Proto.fieldBytes(4, Proto.fieldVarint(closureField, CLOSURE_MOVE));
    }

    function statusRequest() as ByteArray {
        return Proto.fieldBytes(1, []b); // InformationRequest{type: GET_STATUS (0)}
    }

    // ToVCSECMessage asking the car to enroll publicKey once a key card is
    // tapped. Sent over BLE without a RoutableMessage envelope.
    function addKeyRequest(publicKey as ByteArray, role as Number) as ByteArray {
        var permissionChange = Bytes.concat([
            Proto.fieldBytes(1, Proto.fieldBytes(1, publicKey)),
            Proto.fieldVarint(4, role)
        ]);
        // Field order matches Tesla's Go client byte for byte (metadata first).
        var whitelistOperation = Bytes.concat([
            Proto.fieldBytes(6, Proto.fieldVarint(1, KEY_FORM_FACTOR_CLOUD_KEY)),
            Proto.fieldBytes(5, permissionChange)
        ]);
        var unsignedMessage = Proto.fieldBytes(16, whitelistOperation);
        var signedMessage = Bytes.concat([
            Proto.fieldBytes(2, unsignedMessage),
            Proto.fieldVarint(3, VCSEC_SIGNATURE_TYPE_PRESENT_KEY)
        ]);
        return Proto.fieldBytes(1, signedMessage);
    }

    // ---- Responses ----------------------------------------------------------

    // Parses a RoutableMessage into a flat dictionary, or null if malformed.
    function parseRoutable(data as ByteArray) as Dictionary or Null {
        var fields = Proto.decode(data);
        if (fields == null) {
            return null;
        }
        var to = Proto.getMessage(fields, 6);
        var from = Proto.getMessage(fields, 7);
        var status = Proto.getMessage(fields, 12);
        var signature = Proto.getMessage(fields, 13);
        return {
            "toAddress" => Proto.getBytes(to, 2),
            "fromDomain" => Proto.getNumber(from, 1, -1),
            "payload" => Proto.getBytes(fields, 10),
            "sessionInfo" => Proto.getBytes(fields, 15),
            "operationStatus" => Proto.getNumber(status, 1, OPERATION_OK),
            "fault" => Proto.getNumber(status, 2, 0),
            "flags" => Proto.getNumber(fields, 52, 0),
            "requestUuid" => Proto.getBytes(fields, 50),
            "sessionInfoTag" => Proto.getBytes(Proto.getMessage(signature, 6), 1),
            "responseGcm" => Proto.getMessage(signature, 9)
        };
    }

    // Verifies the HMAC tag the vehicle attaches to SessionInfo.
    function verifySessionInfo(key as ByteArray, vin as String, challenge as ByteArray,
                               encodedInfo as ByteArray, tag as ByteArray or Null) as Boolean {
        if (tag == null) {
            return false;
        }
        var infoKey = Crypto.hmacSha256(key, Bytes.fromString("session info"));
        var metadata = Bytes.concat([
            tlv(TAG_SIGNATURE_TYPE, [SIGNATURE_TYPE_HMAC]b),
            tlv(TAG_PERSONALIZATION, Bytes.fromString(vin)),
            tlv(TAG_CHALLENGE, challenge),
            [TAG_END]b
        ]);
        return Bytes.equal(Crypto.hmacSha256(infoKey, Bytes.concat([metadata, encodedInfo])), tag);
    }

    // Signatures.SessionInfo -> dictionary, or null if malformed.
    function parseSessionInfo(encodedInfo as ByteArray) as Dictionary or Null {
        var fields = Proto.decode(encodedInfo);
        if (fields == null) {
            return null;
        }
        return {
            "counter" => Proto.getNumber(fields, 1, 0),
            "publicKey" => Proto.getBytes(fields, 2),
            "epoch" => Proto.getBytes(fields, 3),
            "clockTime" => Proto.getNumber(fields, 4, 0),
            "status" => Proto.getNumber(fields, 5, SESSION_STATUS_OK)
        };
    }

    // Decrypts an AES-GCM response. Returns the plaintext or null.
    function decryptResponse(key as ByteArray, vin as String, response as Dictionary, requestHash as ByteArray) as ByteArray or Null {
        var gcm = response["responseGcm"] as Dictionary or Null;
        var ciphertext = response["payload"] as ByteArray or Null;
        if (gcm == null) {
            return null;
        }
        if (ciphertext == null) {
            ciphertext = []b;
        }
        var nonce = Proto.getBytes(gcm, 1);
        var tag = Proto.getBytes(gcm, 3);
        if (nonce == null || tag == null) {
            return null;
        }
        var metadata = Bytes.concat([
            tlv(TAG_SIGNATURE_TYPE, [SIGNATURE_TYPE_AES_GCM_RESPONSE]b),
            tlv(TAG_DOMAIN, [response["fromDomain"] as Number]b),
            tlv(TAG_PERSONALIZATION, Bytes.fromString(vin)),
            tlv(TAG_COUNTER, Bytes.u32be(Proto.getNumber(gcm, 2, 0))),
            tlv(TAG_FLAGS, Bytes.u32be(response["flags"] as Number)),
            tlv(TAG_REQUEST_HASH, requestHash),
            tlv(TAG_FAULT, Bytes.u32be(response["fault"] as Number)),
            [TAG_END]b
        ]);
        return new Crypto.AesGcm(key).decrypt(nonce, ciphertext, Crypto.sha256(metadata), tag);
    }

    function responseCounter(response as Dictionary) as Number {
        return Proto.getNumber(response["responseGcm"] as Dictionary or Null, 2, 0);
    }

    // VCSEC.FromVCSECMessage -> dictionary describing the outcome.
    function parseFromVcsec(data as ByteArray or Null) as Dictionary {
        var fields = Proto.decode(data == null ? []b : data);
        if (fields == null) {
            return {"malformed" => true};
        }
        var result = {} as Dictionary<String, Object or Null>;
        var commandStatus = Proto.getMessage(fields, 4);
        if (commandStatus != null) {
            result["operationStatus"] = Proto.getNumber(commandStatus, 1, OPERATION_OK);
            var whitelist = Proto.getMessage(commandStatus, 3);
            if (whitelist != null) {
                result["whitelistInfo"] = Proto.getNumber(whitelist, 1, 0);
            }
            var signed = Proto.getMessage(commandStatus, 2);
            if (signed != null) {
                result["signedInfo"] = Proto.getNumber(signed, 2, 0);
            }
        }
        var nominal = Proto.getMessage(fields, 46);
        if (nominal != null) {
            result["nominalError"] = Proto.getNumber(nominal, 1, 1);
        }
        var vehicleStatus = Proto.getMessage(fields, 1);
        if (vehicleStatus != null) {
            result["vehicleStatus"] = parseVehicleStatus(vehicleStatus);
        }
        return result;
    }

    function parseVehicleStatus(fields as Dictionary) as Dictionary {
        var closures = Proto.getMessage(fields, 1);
        var open = [] as Array<String>;
        var names = ["", "Driver door", "Passenger door", "Rear left door", "Rear right door", "Trunk", "Frunk", "Charge port"];
        for (var i = 1; i <= 7; i++) {
            var state = Proto.getNumber(closures, i, 0);
            if (state == 1 || state == 2 || state == 5) { // OPEN, AJAR, OPENING
                open.add(names[i]);
            }
        }
        return {
            "lockState" => Proto.getNumber(fields, 2, -1),
            "sleepState" => Proto.getNumber(fields, 3, 0),
            "userPresent" => Proto.getNumber(fields, 4, 0) == 2,
            "open" => open
        };
    }
}

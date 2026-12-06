// Cross-checks the watch app's protocol messages against Tesla's own
// vehicle-command implementation acting as the vehicle (VCSEC domain).
//
// run.sh copies this file into internal/authentication of a pinned checkout
// of github.com/teslamotors/vehicle-command so it can use the Verifier, which
// is the vehicle side of the protocol.
package authentication

import (
	"bytes"
	"encoding/hex"
	"os"
	"testing"
	"time"

	"google.golang.org/protobuf/proto"

	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/errors"
	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/keys"
	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/signatures"
	universal "github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/universalmessage"
	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/vcsec"
)

// Test keys and session values from pkg/protocol/protocol.md.
const (
	vehiclePrivateHex = "344ee5b466a7cf1eeb12b6f50331db2e5ec5834ef5f4befcfd8cbe55c2528d70"
	clientPublicHex   = "04b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e"
	vin               = "5YJ30123456789ABC"
	epochHex          = "4c463f9cc0d3d26906e982ed224adde6"
	routingHex        = "2c907bd76c640d360b3027dc7404efde"
	handshakeUUIDHex  = "1588d5a30eabc6f8fc9a951b11f6fd11"

	// Values the watch app's unit tests produce for the same inputs.
	unlockRequestHex    = "320208023a1212102c907bd76c640d360b3027dc7404efde52023a076a80010a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e2a390a104c463f9cc0d3d26906e982ed224adde6120cdbf79447fa156674dae1caed1807255f0a00002a10517972ca5fb7da443dead404c4c486109a031058406580528b6a5301391800b4fe9b99a00302"
	addKeyRequestHex    = "0a54125082014d320208092a470a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e20031802"
	handshakeRequestHex = "320208023a1212102c907bd76c640d360b3027dc7404efde72430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e9a03101588d5a30eabc6f8fc9a951b11f6fd11"
)

func mustHex(t *testing.T, s string) []byte {
	t.Helper()
	b, err := hex.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func envOr(name, fallback string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return fallback
}

func newVehicle(t *testing.T) *Verifier {
	t.Helper()
	key := UnmarshalECDHPrivateKey(mustHex(t, vehiclePrivateHex))
	verifier, err := NewVerifier(key, []byte(vin), universal.Domain_DOMAIN_VEHICLE_SECURITY, mustHex(t, clientPublicHex))
	if err != nil {
		t.Fatal(err)
	}
	copy(verifier.epoch[:], mustHex(t, epochHex))
	verifier.counter = 6
	verifier.window = 0
	verifier.timeZero = time.Now().Add(-2650 * time.Second)
	return verifier
}

func vehicleReply(t *testing.T) *universal.RoutableMessage {
	return &universal.RoutableMessage{
		ToDestination: &universal.Destination{
			SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: mustHex(t, routingHex)},
		},
		FromDestination: &universal.Destination{
			SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY},
		},
	}
}

func TestWatchKeyHandshakeRequest(t *testing.T) {
	var request universal.RoutableMessage
	if err := proto.Unmarshal(mustHex(t, envOr("WATCHKEY_HANDSHAKE", handshakeRequestHex)), &request); err != nil {
		t.Fatal(err)
	}
	if request.GetToDestination().GetDomain() != universal.Domain_DOMAIN_VEHICLE_SECURITY {
		t.Fatalf("wrong domain: %v", request.GetToDestination())
	}
	if !bytes.Equal(request.GetSessionInfoRequest().GetPublicKey(), mustHex(t, clientPublicHex)) {
		t.Fatal("session info request does not carry the client public key")
	}
	if !bytes.Equal(request.GetFromDestination().GetRoutingAddress(), mustHex(t, routingHex)) {
		t.Fatal("wrong routing address")
	}
}

func TestWatchKeySessionInfoResponse(t *testing.T) {
	vehicle := newVehicle(t)
	info, tag, err := vehicle.SignedSessionInfo(mustHex(t, handshakeUUIDHex))
	if err != nil {
		t.Fatal(err)
	}
	reply := vehicleReply(t)
	reply.Payload = &universal.RoutableMessage_SessionInfo{SessionInfo: info}
	reply.SubSigData = &universal.RoutableMessage_SignatureData{SignatureData: &signatures.SignatureData{
		SigType: &signatures.SignatureData_SessionInfoTag{SessionInfoTag: &signatures.HMAC_Signature_Data{Tag: tag}},
	}}
	reply.RequestUuid = mustHex(t, handshakeUUIDHex)
	encoded, err := proto.Marshal(reply)
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("SESSION_INFO_RESPONSE=%x", encoded)
}

func TestWatchKeyUnlockRequest(t *testing.T) {
	vehicle := newVehicle(t)
	var request universal.RoutableMessage
	if err := proto.Unmarshal(mustHex(t, envOr("WATCHKEY_REQUEST", unlockRequestHex)), &request); err != nil {
		t.Fatal(err)
	}
	plaintext, err := vehicle.Verify(&request)
	if err != nil {
		t.Fatalf("vehicle rejected the watch's request: %v", err)
	}
	var command vcsec.UnsignedMessage
	if err := proto.Unmarshal(plaintext, &command); err != nil {
		t.Fatal(err)
	}
	if action, ok := command.SubMessage.(*vcsec.UnsignedMessage_RKEAction); !ok || action.RKEAction != vcsec.RKEAction_E_RKE_ACTION_UNLOCK {
		t.Fatalf("decrypted command is not RKE unlock: %v", &command)
	}
	if request.Flags != 1<<universal.Flags_FLAG_ENCRYPT_RESPONSE {
		t.Fatalf("unexpected flags %d", request.Flags)
	}

	// Encrypted vehicle replies the watch must decrypt: success (empty
	// FromVCSECMessage) and a "not in park" nominal error.
	id := RequestID(&request)
	nominal, err := proto.Marshal(&vcsec.FromVCSECMessage{SubMessage: &vcsec.FromVCSECMessage_NominalError{
		NominalError: &errors.NominalError{GenericError: errors.GenericError_E_GENERICERROR_VEHICLE_NOT_IN_PARK},
	}})
	if err != nil {
		t.Fatal(err)
	}
	for i, payload := range [][]byte{{}, nominal} {
		reply := vehicleReply(t)
		reply.Payload = &universal.RoutableMessage_ProtobufMessageAsBytes{ProtobufMessageAsBytes: payload}
		if err := vehicle.Encrypt(reply, id, uint32(i+1)); err != nil {
			t.Fatal(err)
		}
		encoded, err := proto.Marshal(reply)
		if err != nil {
			t.Fatal(err)
		}
		t.Logf("ENCRYPTED_RESPONSE_%d=%x", i, encoded)
	}
}

func TestWatchKeyAddKeyRequest(t *testing.T) {
	unsigned, err := proto.Marshal(&vcsec.UnsignedMessage{
		SubMessage: &vcsec.UnsignedMessage_WhitelistOperation{
			WhitelistOperation: &vcsec.WhitelistOperation{
				SubMessage: &vcsec.WhitelistOperation_AddKeyToWhitelistAndAddPermissions{
					AddKeyToWhitelistAndAddPermissions: &vcsec.PermissionChange{
						Key:     &vcsec.PublicKey{PublicKeyRaw: mustHex(t, clientPublicHex)},
						KeyRole: keys.Role_ROLE_DRIVER,
					},
				},
				MetadataForKey: &vcsec.KeyMetadata{KeyFormFactor: vcsec.KeyFormFactor_KEY_FORM_FACTOR_CLOUD_KEY},
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	expected, err := proto.Marshal(&vcsec.ToVCSECMessage{SignedMessage: &vcsec.SignedMessage{
		ProtobufMessageAsBytes: unsigned,
		SignatureType:          vcsec.SignatureType_SIGNATURE_TYPE_PRESENT_KEY,
	}})
	if err != nil {
		t.Fatal(err)
	}
	if got := envOr("WATCHKEY_ADD_KEY", addKeyRequestHex); got != hex.EncodeToString(expected) {
		t.Fatalf("add-key request mismatch\n got: %s\nwant: %x", got, expected)
	}
}

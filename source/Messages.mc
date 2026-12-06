import Toybox.Lang;

// User-facing text for operations and vehicle error codes.
module Messages {

    const WHITELIST_ALREADY_ADDED = 13;

    function progressText(op as Number) as String {
        switch (op) {
            case KeyController.OP_LOCK: return "Locking";
            case KeyController.OP_TRUNK: return "Opening trunk";
            case KeyController.OP_FRUNK: return "Opening frunk";
            case KeyController.OP_DRIVE: return "Enabling drive";
            default: return "Unlocking";
        }
    }

    function doneText(op as Number) as String {
        switch (op) {
            case KeyController.OP_LOCK: return "Locked";
            case KeyController.OP_TRUNK: return "Trunk opened";
            case KeyController.OP_FRUNK: return "Frunk opened";
            case KeyController.OP_DRIVE: return "Ready to drive";
            default: return "Unlocked";
        }
    }

    // Shown when the command went out but the car's reply arrived garbled, so it is unconfirmed.
    function sentText(op as Number) as String {
        switch (op) {
            case KeyController.OP_LOCK: return "Lock sent";
            case KeyController.OP_DRIVE: return "Drive sent";
            default: return "Unlock sent";
        }
    }

    function doneDetail(op as Number) as String or Null {
        return op == KeyController.OP_DRIVE ? "Press the brake and shift within 2 minutes" : null;
    }

    // UniversalMessage.MessageFault_E
    function fault(code as Number) as String {
        switch (code) {
            case 1: return "Car busy, try again";
            case 2: return "Car timed out, try again";
            case 3: return "Watch key not on this car";
            case 4: return "Watch key disabled";
            case 5: return "Signature rejected";
            case 6: return "Counter rejected";
            case 7: return "Not allowed for this key";
            case 11: return "Car still waking, try again";
            case 12: return "Wrong car (VIN)";
            case 14: return "Car keychain full";
            case 15: return "Car restarted, try again";
            case 17: return "Command expired, try again";
            case 21: return "Mobile access disabled in car";
            default: return "Car error " + code;
        }
    }

    // Errors.GenericError_E
    function nominalError(code as Number) as String {
        switch (code) {
            case 2: return "Close all doors first";
            case 3: return "Already done";
            case 4: return "Disabled for this user";
            case 5: return "Car not in Park";
            case 6: return "Not authorized";
            case 7: return "Not allowed over Bluetooth";
            default: return "Car refused command";
        }
    }

    // VCSEC.WhitelistOperation_information_E
    function whitelist(code as Number) as String {
        switch (code) {
            case 4: return "Car keychain is full. Remove a key in the car";
            case 5: return "Key card has no permission to add keys";
            case 14: return "Place the key card on the console reader";
            case 24: return "Rejected on the car screen";
            case 25: return "Timed out waiting for key card tap";
            case 26: return "Timed out waiting for confirmation on the car screen";
            case 27: return "Turn off Valet Mode first";
            case 28: return "Cancelled";
            default: return "Car error " + code;
        }
    }

    // VCSEC.VehicleLockState_E
    function lockState(code as Number) as String {
        switch (code) {
            case 0: return "Unlocked";
            case 1: return "Locked";
            case 2: return "Locked (inside)";
            case 3: return "Partly unlocked";
            default: return "Status unknown";
        }
    }

    function statusDetail(status as Dictionary) as String {
        var open = status["open"] as Array<String>;
        var text = open.size() == 0 ? "All closed" : "Open: " + join(open);
        if ((status["sleepState"] as Number) == 2) {
            text += "\nCar asleep";
        }
        if (status["userPresent"] as Boolean) {
            text += "\nSomeone inside";
        }
        return text;
    }

    function join(items as Array<String>) as String {
        var text = "";
        for (var i = 0; i < items.size(); i++) {
            text += (i > 0 ? ", " : "") + items[i];
        }
        return text;
    }
}

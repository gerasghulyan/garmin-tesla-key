import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Button-driven VIN entry: UP/DOWN cycle the character, START accepts it,
// BACK deletes the last character (or leaves when empty).
class VinEntryView extends WatchUi.View {

    const VIN_LENGTH = 17;
    const CHARSET = "0123456789ABCDEFGHJKLMNPRSTUVWXYZ"; // VINs never use I, O or Q

    var vin as String = "";
    var charIndex as Number = 0;

    function initialize() {
        View.initialize();
    }

    function isComplete() as Boolean {
        return vin.length() >= VIN_LENGTH;
    }

    function currentChar() as String {
        return CHARSET.substring(charIndex, charIndex + 1) as String;
    }

    function step(delta as Number) as Void {
        charIndex = (charIndex + delta + CHARSET.length()) % CHARSET.length();
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        y = Ui.text(dc, "VIN " + (vin.length() + 1) + "/" + VIN_LENGTH, Graphics.FONT_XTINY, y);
        y = Ui.text(dc, currentChar(), Graphics.FONT_MEDIUM, y + 2);
        var entered = vin.length() > 9
            ? vin.substring(0, 9) + "\n" + vin.substring(9, vin.length())
            : (vin.length() == 0 ? "-" : vin);
        y = Ui.text(dc, entered, Graphics.FONT_XTINY, y + 4);
        Ui.text(dc, "UP/DOWN change\nSTART next", Graphics.FONT_XTINY, y + 4);
    }
}

class VinEntryDelegate extends WatchUi.BehaviorDelegate {

    private var _view as VinEntryView;

    function initialize(view as VinEntryView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onPreviousPage() as Boolean {
        _view.step(-1);
        return true;
    }

    function onNextPage() as Boolean {
        _view.step(1);
        return true;
    }

    function onSelect() as Boolean {
        _view.vin += _view.currentChar();
        if (_view.isComplete()) {
            Flows.chooseRole(_view.vin);
        } else {
            WatchUi.requestUpdate();
        }
        return true;
    }

    function onBack() as Boolean {
        var vin = _view.vin;
        if (vin.length() == 0) {
            WatchUi.popView(WatchUi.SLIDE_RIGHT);
        } else {
            _view.vin = vin.substring(0, vin.length() - 1) as String;
            WatchUi.requestUpdate();
        }
        return true;
    }
}

// Explains the key card step before a pairing request is sent.
class PairIntroView extends WatchUi.View {

    private var _index as Number;

    function initialize(index as Number) {
        View.initialize();
        _index = index;
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        var car = KeyStore.getCar(_index);
        if (car != null) {
            y = Ui.text(dc, "Pair " + KeyStore.carLabel(car), Graphics.FONT_XTINY, y);
        }
        y = Ui.text(dc, "Sit in the car with your key card", Graphics.FONT_XTINY, y + 4);
        Ui.text(dc, "START: begin", Graphics.FONT_SMALL, y + 6);
    }
}

class PairIntroDelegate extends WatchUi.BehaviorDelegate {

    private var _index as Number;

    function initialize(index as Number) {
        BehaviorDelegate.initialize();
        _index = index;
    }

    function onSelect() as Boolean {
        Flows.pushOperation(KeyController.OP_PAIR, _index, true);
        return true;
    }
}

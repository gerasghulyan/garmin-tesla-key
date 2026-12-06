import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// Start screen: START unlocks the selected car, UP locks it.
class HomeView extends WatchUi.View {

    function initialize() {
        View.initialize();
    }

    // Connects in the background while the screen is up, so a press only sends the command.
    function onShow() as Void {
        var app = getApp();
        if (Flows.selectedCar() != null) {
            app.controller.prepare(app.selectedCar);
        }
    }

    function onUpdate(dc as Graphics.Dc) as Void {
        Ui.clear(dc);
        var y = Ui.contentTop(dc);
        var car = Flows.selectedCar();
        if (car == null) {
            y = Ui.text(dc, "Tesla Key", Graphics.FONT_SMALL, y);
            y = Ui.text(dc, "No car added yet", Graphics.FONT_XTINY, y + 6);
            Ui.text(dc, "START: add car", Graphics.FONT_XTINY, y + 6);
            return;
        }
        y = Ui.text(dc, KeyStore.carLabel(car), Graphics.FONT_XTINY, y);
        y = Ui.text(dc, "START: Unlock", Graphics.FONT_SMALL, y + 6);
        y = Ui.text(dc, "UP: Lock", Graphics.FONT_SMALL, y + 2);
        Ui.text(dc, "DOWN: more", Graphics.FONT_XTINY, y + 4);
    }
}

class HomeDelegate extends WatchUi.BehaviorDelegate {

    function initialize() {
        BehaviorDelegate.initialize();
    }

    function onSelect() as Boolean {
        if (Flows.selectedCar() == null) {
            Flows.startAddCar();
        } else {
            Flows.runOperation(KeyController.OP_UNLOCK);
        }
        return true;
    }

    function onPreviousPage() as Boolean {
        if (Flows.selectedCar() != null) {
            Flows.runOperation(KeyController.OP_LOCK);
        }
        return true;
    }

    function onNextPage() as Boolean {
        Flows.showActions();
        return true;
    }

    function onMenu() as Boolean {
        Flows.showActions();
        return true;
    }
}

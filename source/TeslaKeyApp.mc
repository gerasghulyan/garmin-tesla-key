import Toybox.Application;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.WatchUi;

class TeslaKeyApp extends Application.AppBase {

    var link as BleLink;
    var controller as KeyController;
    var selectedCar as Number = 0;

    function initialize() {
        AppBase.initialize();
        link = new BleLink();
        controller = new KeyController(link);
    }

    function onStart(state as Dictionary?) as Void {
        BluetoothLowEnergy.setDelegate(link);
        link.registerProfile();
        selectedCar = KeyStore.defaultCar();
    }

    function onStop(state as Dictionary?) as Void {
        controller.cancel();
        link.disconnect();
    }

    function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        return [new HomeView(), new HomeDelegate()];
    }
}

function getApp() as TeslaKeyApp {
    return Application.getApp() as TeslaKeyApp;
}

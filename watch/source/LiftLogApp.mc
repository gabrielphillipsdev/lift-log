import Toybox.Application;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.Timer;
import Toybox.WatchUi;

var gSession = null;   // LiftSession or null
var gCardio = null;    // CardioSession or null
var gDayMenu = null;   // DayMenu while it's on screen

class LiftLogApp extends Application.AppBase {
    var timer = null;
    var ticks = 0;

    function initialize() {
        AppBase.initialize();
    }

    // onStart also runs for the glance, where only (:glance) code is loaded -- calling Net there
    // crashes. The full-app startup lives in getInitialView, which the glance never calls.
    function onStart(state as Dictionary?) as Void {
    }

    function onStop(state as Dictionary?) as Void {
        if (timer != null) { timer.stop(); }
    }

    function tick() as Void {
        try {
            if (gSession != null) { (gSession as LiftSession).tick(); }
            // every 3 min (sets also sync right after logging); easy on the battery
            ticks += 1;
            if (gSession != null && ticks % 180 == 0 && !(gSession as LiftSession).inSet) { Net.sync(); }
        } catch (e) {
            Report.error("tick", e);
        }
        WatchUi.requestUpdate();
    }

    function onSettingsChanged() as Void {
        Net.sync();
    }

    function getInitialView() {
        if (Toybox has :Sensor) { Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]); }
        timer = new Timer.Timer();
        timer.start(method(:tick), 1000, true);
        Net.sync();
        return [new MainMenu(), new MainDelegate()];
    }

    (:glance)
    function getGlanceView() {
        return [new WaterGlance()];
    }
}

function getApp() as LiftLogApp {
    return Application.getApp() as LiftLogApp;
}

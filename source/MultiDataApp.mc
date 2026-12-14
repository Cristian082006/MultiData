using Toybox.Application;
using Toybox.Background;
using Toybox.Lang;
using Toybox.System;
using Toybox.Time;
using Toybox.WatchUi;

(:background)
class MultiDataApp extends Application.AppBase {
    // Watch faces may only request temporal events at least 5 minutes apart.
    const OWM_REFRESH_SECONDS = 300;
    const OWM_FIRST_FETCH_DELAY = 300;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(state) {
        // The system also calls onStart in the background process, where property
        // writes and UI access are forbidden.
        scheduleOwmRefresh(false);
    }

    function getInitialView() {
        // Data may have been produced by the service while the app was not running.
        var pending = Background.getBackgroundData();
        if (pending != null) { MultiDataPropertyStore.applyOwmData(pending); }
        var view = new MultiDataView(false);
        return [view, new MultiDataDelegate(view)];
    }

    function onSettingsChanged() {
        scheduleOwmRefresh(true);
        WatchUi.requestUpdate();
    }

    (:background)
    function getServiceDelegate() {
        return [new MultiDataOwmServiceDelegate()];
    }

    function onBackgroundData(data) {
        if (MultiDataPropertyStore.applyOwmData(data)) {
            WatchUi.requestUpdate();
        }
    }

    // Registers (or cancels) the periodic OpenWeatherMap fetch. Only the active
    // watch face receives temporal events, so this is re-applied on every start.
    function scheduleOwmRefresh(immediate as Lang.Boolean) as Void {
        if (Application.Properties.getValue("weatherSource") != 1) {
            try {
                Background.deleteTemporalEvent();
            } catch (e) {
                // No temporal event registered yet: nothing to delete.
            }
            return;
        }
        // onStart() also runs in the background process; do not overwrite the
        // event the service already queued for itself.
        if (!immediate && Background.getTemporalEventRegisteredTime() != null) { return; }
        var delay = immediate ? OWM_FIRST_FETCH_DELAY : OWM_REFRESH_SECONDS;
        try {
            Background.registerForTemporalEvent(new Time.Duration(delay));
        } catch (e) {
            try {
                Background.registerForTemporalEvent(new Time.Duration(OWM_REFRESH_SECONDS));
            } catch (e2) {
                System.println("MultiData OWM: could not schedule refresh");
            }
        }
    }
}

// Property writes must not happen inside the (:background) application class.
class MultiDataPropertyStore {
    static function applyOwmData(data) as Lang.Boolean {
        if (data == null || !(data instanceof Lang.Dictionary)) { return false; }
        var keys = ["owmTemp", "owmHumidity", "owmWind", "owmPlace", "owmUpdated",
                    "owmLow", "owmHigh", "owmSunrise", "owmSunset", "owmPressure",
                    "owmCloud", "owmFeels"];
        var changed = false;
        for (var i = 0; i < keys.size(); i += 1) {
            var value = data[keys[i]];
            if (value != null) {
                Application.Properties.setValue(keys[i], value.toString());
                changed = true;
            }
        }
        return changed;
    }
}

class MultiDataDelegate extends WatchUi.WatchFaceDelegate {
    var mView;

    function initialize(view) {
        WatchFaceDelegate.initialize();
        mView = view;
    }

    function onTap(clickEvent) {
        var coords = clickEvent.getCoordinates();
        var selected = mView.getTappedSlot(coords[0], coords[1]);
        if (selected != null) {
            WatchUi.pushView(new MultiDataSlotMenu(selected),
                new MultiDataSlotDelegate(selected), WatchUi.SLIDE_RIGHT);
            return true;
        }
        return false;
    }
}

class MultiDataSlotMenu extends WatchUi.Menu {
    function initialize(slot) {
        Menu.initialize();
        setTitle("Field " + slot.format("%d"));
        var options = MultiDataSettingsData.options();
        for (var i = 0; i < options.size(); i += 1) {
            addItem(options[i], MultiDataSettingsData.optionIdentifier(i));
        }
    }
}

class MultiDataSlotDelegate extends WatchUi.MenuInputDelegate {
    var mSlot = 1;

    function initialize(slot) {
        MenuInputDelegate.initialize();
        mSlot = slot;
    }

    function onMenuItem(item) {
        var optionIds = MultiDataSettingsData.optionIdentifiers();
        for (var i = 0; i < optionIds.size(); i += 1) {
            if (item == optionIds[i]) {
                Application.Properties.setValue("slot" + mSlot.format("%d"), i);
                break;
            }
        }
        WatchUi.requestUpdate();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

class MultiDataSettingsData {
    // Same order as resources/settings/settings.xml, grouped by category:
    // activity, health, weather, time & date, location, training, device.
    static function options() {
        return [
            "None",
            "Steps", "Step goal", "Distance", "Floors climbed", "Floors descended",
            "Floors goal", "Meters climbed", "Elevation", "Active calories",
            "Total calories", "Active minutes today", "Active minutes week", "Move bar",
            "Heart rate", "Body Battery", "SpO2", "VO2 Max", "Respiration",
            "Stress", "Recovery", "Sleep score",
            "Temperature", "Low/High", "Feels like", "Dew point", "Rain chance",
            "Precip forecast", "Wind", "Wind direction", "Humidity", "Pressure",
            "Cloud cover", "UV index", "Sun event (auto)",
            "Day of week", "Week number", "Next event", "Notifications",
            "UTC time", "Local time", "Location",
            "Race 5K", "Race 10K", "Race half marathon", "Race marathon",
            "Training status", "Weekly run", "Weekly bike",
            "Ski distance", "Swim distance",
            "Battery", "Low/High tomorrow"
        ];
    }

    static function optionIdentifiers() {
        return [:option0, :option1, :option2, :option3, :option4, :option5,
                :option6, :option7, :option8, :option9, :option10, :option11,
                :option12, :option13, :option14, :option15, :option16, :option17,
                :option18, :option19, :option20, :option21, :option22, :option23,
                :option24, :option25, :option26, :option27, :option28, :option29,
                :option30, :option31, :option32, :option33, :option34, :option35,
                :option36, :option37, :option38, :option39, :option40, :option41,
                :option42, :option43, :option44, :option45, :option46, :option47,
                :option48, :option49, :option50, :option51, :option52];
    }

    static function optionIdentifier(index) { return optionIdentifiers()[index]; }
}

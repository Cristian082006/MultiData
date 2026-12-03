using Toybox.Application;
using Toybox.Background;
using Toybox.Communications;
using Toybox.Lang;
using Toybox.Position;
using Toybox.System;
using Toybox.Time;

// OpenWeatherMap fetch runs in a background service: watch faces cannot use
// networking from the foreground process. Results are handed back through
// Background.exit() and stored in app properties by onBackgroundData().
(:background)
class MultiDataOwmServiceDelegate extends System.ServiceDelegate {
    const OWM_ENDPOINT = "https://api.openweathermap.org/data/2.5/weather";
    const OWM_REFRESH_SECONDS = 300;

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() {
        // Always terminate the service: a background process that never exits is
        // killed by the system and can get the watch face flagged as unstable.
        try {
            fetch();
        } catch (e) {
            System.println("MultiData OWM: unexpected error " + e);
            Background.exit(null);
        }
    }

    function fetch() as Void {
        var props = Application.Properties;
        if (props.getValue("weatherSource") != 1) {
            Background.exit(null);
            return;
        }
        // Queue the next refresh first, so a failed request does not stop updates.
        queueNextRefresh();

        var key = props.getValue("owmApiKey");
        var city = props.getValue("owmCity");
        if (key == null || key.toString().length() == 0) {
            System.println("MultiData OWM: missing API key");
            Background.exit(null);
            return;
        }

        // Prefer the device position so the weather and place name follow the
        // user. The configured city is only a fallback when there is no fix.
        var url = OWM_ENDPOINT + "?units=metric&appid=" + key.toString();
        var degrees = currentDegrees();
        if (degrees != null) {
            url += "&lat=" + degrees[0].format("%.4f") + "&lon=" + degrees[1].format("%.4f");
            System.println("MultiData OWM: using position " + degrees[0].format("%.4f") + ", " + degrees[1].format("%.4f"));
        } else if (city != null && city.toString().length() > 0) {
            url += "&q=" + encode(city.toString());
            System.println("MultiData OWM: using city " + city.toString());
        } else {
            System.println("MultiData OWM: no position and no city configured");
            Background.exit(null);
            return;
        }

        System.println("MultiData OWM: requesting weather");
        try {
            Communications.makeWebRequest(url, null, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onResponse));
        } catch (e) {
            System.println("MultiData OWM: request could not start " + e);
            Background.exit(null);
        }
    }

    // Last known [lat, lon] from the system, or null when there is no fix.
    function currentDegrees() {
        try {
            var info = Position.getInfo();
            if (info == null || info.position == null) { return null; }
            var degrees = info.position.toDegrees();
            if (degrees == null || degrees.size() < 2) { return null; }
            return degrees;
        } catch (e) {
            return null;
        }
    }

    function queueNextRefresh() as Void {
        try {
            Background.registerForTemporalEvent(new Time.Duration(OWM_REFRESH_SECONDS));
        } catch (e) {
            System.println("MultiData OWM: could not queue next refresh");
        }
    }

    function onResponse(responseCode as Lang.Number,
                        data as Lang.Dictionary or Lang.String or Lang.ByteArray or Null) as Void {
        if (responseCode != 200 || data == null || !(data instanceof Lang.Dictionary)) {
            System.println("MultiData OWM: request failed (HTTP " + responseCode + ")");
            Background.exit(null);
            return;
        }

        var result = {} as Lang.Dictionary;
        var main = data["main"];
        var wind = data["wind"];
        var sys = data["sys"];
        var clouds = data["clouds"];
        if (main != null && main instanceof Lang.Dictionary) {
            if (main["temp"] != null) {
                result["owmTemp"] = Math.round(main["temp"]).toNumber().toString();
            }
            if (main["temp_min"] != null) {
                result["owmLow"] = Math.round(main["temp_min"]).toNumber().toString();
            }
            if (main["temp_max"] != null) {
                result["owmHigh"] = Math.round(main["temp_max"]).toNumber().toString();
            }
            if (main["feels_like"] != null) {
                result["owmFeels"] = Math.round(main["feels_like"]).toNumber().toString();
            }
            if (main["humidity"] != null) {
                result["owmHumidity"] = Math.round(main["humidity"]).toNumber().toString();
            }
            if (main["pressure"] != null) {
                result["owmPressure"] = Math.round(main["pressure"]).toNumber().toString();
            }
        }
        if (wind != null && wind instanceof Lang.Dictionary && wind["speed"] != null) {
            // OpenWeatherMap reports m/s; the watch face stores km/h.
            result["owmWind"] = Math.round(wind["speed"] * 3.6).toNumber().toString();
        }
        if (clouds != null && clouds instanceof Lang.Dictionary && clouds["all"] != null) {
            result["owmCloud"] = Math.round(clouds["all"]).toNumber().toString();
        }
        if (sys != null && sys instanceof Lang.Dictionary) {
            if (sys["sunrise"] != null) { result["owmSunrise"] = sys["sunrise"].toString(); }
            if (sys["sunset"] != null) { result["owmSunset"] = sys["sunset"].toString(); }
        }
        if (data["name"] != null) {
            result["owmPlace"] = data["name"].toString();
        }
        if (data["dt"] != null) {
            result["owmUpdated"] = data["dt"].toString();
        }

        System.println("MultiData OWM: " + result["owmTemp"] + " C, " +
                       result["owmHumidity"] + "%, " + result["owmWind"] + " km/h, " +
                       result["owmPlace"]);
        Background.exit(result);
    }

    // Percent-encodes the city for the query string. Safe characters are kept
    // as-is (including the comma used by "City,CC"), everything else is UTF-8 hex.
    function encode(raw as Lang.String) as Lang.String {
        var bytes = raw.toUtf8Array();
        var hex = "0123456789ABCDEF";
        var out = "";
        for (var i = 0; i < bytes.size(); i += 1) {
            var b = bytes[i];
            var safe = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) ||
                       b == 45 || b == 46 || b == 95 || b == 126 || b == 44;
            if (safe) {
                out += b.toChar();
            } else {
                out += "%" + hex.substring((b >> 4) & 15, ((b >> 4) & 15) + 1) +
                       hex.substring(b & 15, (b & 15) + 1);
            }
        }
        return out;
    }
}

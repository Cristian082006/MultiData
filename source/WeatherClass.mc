using Toybox.Weather as Weather;
using Toybox.Math;

// One place that decides what a Garmin weather condition means, so the label, the icon,
// the rain-chance slot and the precipitation forecast can never disagree.
//
// Every condition falls into exactly one of three modes:
//   DRY    - nothing is falling and nothing is announced (Clear, Cloudy, Fog, Dust, Windy)
//   ACTIVE - precipitation is falling right now (Rain, Snow, Hail, Thunderstorms, ...)
//   CHANCE - the condition only announces a probability ("Chance of showers", ...), so it
//            must never be reported as "now".
module WeatherClass {
    const DRY = 0;
    const ACTIVE = 1;
    const CHANCE = 2;

    // Conditions that only name a probability. Garmin sends these ahead of an event.
    function chanceOnly(c) {
        if (c == null) { return false; }
        return c == Weather.CONDITION_CHANCE_OF_SHOWERS ||
               c == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS ||
               c == Weather.CONDITION_CHANCE_OF_SNOW ||
               c == Weather.CONDITION_CHANCE_OF_RAIN_SNOW ||
               c == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN ||
               c == Weather.CONDITION_CLOUDY_CHANCE_OF_SNOW ||
               c == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN_SNOW;
    }

    // Conditions that put water, ice or hail on the ground right now.
    function falling(c) {
        if (c == null) { return false; }
        // Rain and showers
        if (c == Weather.CONDITION_RAIN || c == Weather.CONDITION_LIGHT_RAIN ||
            c == Weather.CONDITION_HEAVY_RAIN || c == Weather.CONDITION_SHOWERS ||
            c == Weather.CONDITION_LIGHT_SHOWERS || c == Weather.CONDITION_HEAVY_SHOWERS ||
            c == Weather.CONDITION_SCATTERED_SHOWERS || c == Weather.CONDITION_DRIZZLE ||
            c == Weather.CONDITION_UNKNOWN_PRECIPITATION) { return true; }
        // Thunderstorms and severe storms
        if (c == Weather.CONDITION_THUNDERSTORMS || c == Weather.CONDITION_SCATTERED_THUNDERSTORMS ||
            c == Weather.CONDITION_TORNADO || c == Weather.CONDITION_HURRICANE ||
            c == Weather.CONDITION_TROPICAL_STORM) { return true; }
        // Snow
        if (c == Weather.CONDITION_SNOW || c == Weather.CONDITION_LIGHT_SNOW ||
            c == Weather.CONDITION_HEAVY_SNOW || c == Weather.CONDITION_FLURRIES) { return true; }
        // Mixed precipitation
        if (c == Weather.CONDITION_RAIN_SNOW || c == Weather.CONDITION_LIGHT_RAIN_SNOW ||
            c == Weather.CONDITION_HEAVY_RAIN_SNOW || c == Weather.CONDITION_WINTRY_MIX) { return true; }
        // Freezing and frozen precipitation
        if (c == Weather.CONDITION_FREEZING_RAIN || c == Weather.CONDITION_SLEET ||
            c == Weather.CONDITION_ICE || c == Weather.CONDITION_ICE_SNOW) { return true; }
        return c == Weather.CONDITION_HAIL;
    }

    function mode(c) {
        if (c == null) { return DRY; }
        if (chanceOnly(c)) { return CHANCE; }
        if (falling(c)) { return ACTIVE; }
        return DRY;
    }

    // A chance-only condition below this percentage is background noise: it is not
    // announced and it does not get an hour next to it.
    const CHANCE_MIN = 30;
    // A plain percentage needs this much before it is treated as a forecast of precipitation.
    // Kept equal to CHANCE_MIN: a day the provider calls "cloudy, 33 %" is the same promise as a
    // "chance of showers" condition, and the wearer expects the rain the forecast app shows.
    const RAIN_LIKELY = 30;
    // How old the current observation may be before it stops being evidence about this
    // minute. Garmin hands over the last observation its provider stored, so a shower that
    // ended at 11:00 would otherwise keep the rain-chance slot at 100 and the forecast slot
    // announcing "now" for the rest of the afternoon. Tune the 90 here.
    const STALE_SECONDS = 90 * 60;

    // What this entry announces, or null when it announces nothing: the label of the kind
    // that is falling or expected. This is the one decision both the rain-chance slot and
    // the precipitation forecast use, so the two can never disagree.
    function entryKind(c, chance) {
        if (falling(c)) {
            // Precipitation with a chance of zero contradicts itself, exactly like an
            // observation doing the same: it is not a forecast of anything, and announcing it
            // would print "Rain in 1h" next to a 0 %.
            if (chance != null && chance <= 0) { return null; }
            return label(c);
        }
        if (chanceOnly(c)) {
            if (chance == null || chance >= CHANCE_MIN) { return label(c); }
            return null;
        }
        if (chance != null && chance >= RAIN_LIKELY) { return "Rain"; }
        return null;
    }

    // The nearest percentage any forecast entry carries. Garmin leaves the current reading
    // empty whenever precipitation is falling, so the numbers have to come from ahead.
    function nearestChance(hours, days) {
        if (hours != null) {
            for (var i = 0; i < hours.size(); i += 1) {
                if (hours[i] != null && hours[i][:p] != null) { return hours[i][:p]; }
            }
        }
        if (days != null) {
            for (var j = 0; j < days.size(); j += 1) {
                if (days[j] != null && days[j][:p] != null) { return days[j][:p]; }
            }
        }
        return null;
    }

    // One decision for both weather slots, from plain records so it can be exercised
    // without a device:
    //   current = {:c => condition, :p => chance, :stale => true when the observation is old}
    //   hours   = [{:t => seconds from now, :c => condition, :p => chance, :h => "HH:MM"}, ...]
    //   days    = [{:t => seconds from now, :c => condition, :p => chance}, ...]
    // Returns
    //   :chance    percentage for the rain-chance slot (null when nothing is known)
    //   :hour      "HH:MM" to print under it, from the same entry as :chance
    //   :kind      precipitation label that percentage is about, so the icon can follow it
    //   :whenLabel label for the precipitation forecast slot
    //   :when      "now", "soon", "in 3h", "in 2d" or null
    //   :currentLabel what the observation itself may be called, or null when it may not speak
    function decide(current, hours, days, windowHours) {
        var conditionNow = current == null ? null : current[:c];
        var chanceNow = current == null ? null : current[:p];
        // A stale observation can describe a shower that is already over, so neither its
        // condition nor its percentage is allowed to speak about this minute. The forecast
        // entries are the only ones that carry a moment of their own, so they answer instead.
        // The same goes for an observation that contradicts itself: a condition announcing
        // precipitation together with a percentage of zero. One of the two is wrong, and a
        // slot cannot print "Rain now" next to "0 %" and stay believable.
        var contradicts = (falling(conditionNow) || chanceOnly(conditionNow)) &&
                          chanceNow != null && chanceNow <= 0;
        var stale = (current != null && current[:stale] == true) || contradicts;
        // What the observation may still be called: the sky does not expire the way a shower
        // does, so a stale "Cloudy" stays useful while a stale "Rain" is already history.
        var currentLabel = label(conditionNow);
        if (stale && isPrecipLabel(currentLabel)) { currentLabel = null; }
        var result = {:chance => stale ? null : chanceNow, :hour => null, :kind => null,
            :whenLabel => null, :when => null, :currentLabel => currentLabel};

        // 1) What is falling right now. Nothing to count down to.
        var fallingNow = (!stale && falling(conditionNow)) ? label(conditionNow) : null;
        if (fallingNow != null) {
            result[:kind] = fallingNow;
            result[:whenLabel] = fallingNow;
            result[:when] = "now";
            // The percentage stays as Garmin sent it. A fresh observation says it is raining,
            // but not with what probability: 100 would be a number the watch invented and
            // cannot back up, and the slot prints the condition instead when it has no figure.
            return result;
        }
        // 2) A condition that only announces a probability: about now, but not falling yet.
        var soonNow = (!stale && chanceOnly(conditionNow)) ? label(conditionNow) : null;
        if (soonNow != null) {
            result[:kind] = soonNow;
            result[:whenLabel] = soonNow;
            result[:when] = "soon";
            // The condition names a probability but Garmin may send no number with it: the
            // nearest forecast percentage is the only figure this slot can show.
            if (result[:chance] == null) { result[:chance] = nearestChance(hours, days); }
            return result;
        }

        // 3) The first hour inside the window that is worth announcing, and the highest
        // percentage of that same window as the fallback answer.
        var best = result[:chance];
        var firstHourKnown = null;
        var scanned = false;
        if (hours != null) {
            for (var i = 0; i < hours.size(); i += 1) {
                var e = hours[i];
                if (e == null) { continue; }
                var t = e[:t];
                if (t != null && t <= 0) { continue; }
                if (t != null && t > windowHours * 3600) { break; }
                scanned = true;
                if (e[:p] != null && (best == null || e[:p] > best)) { best = e[:p]; }
                if (firstHourKnown == null && e[:p] != null) { firstHourKnown = e[:p]; }
                var kind = entryKind(e[:c], e[:p]);
                if (kind == null) { continue; }
                result[:chance] = e[:p] == null ? result[:chance] : e[:p];
                // The hour belongs to the percentage beside it, so it is only carried when the
                // entry has a percentage of its own: an hour under a figure that came from
                // somewhere else would read as that figure's forecast time.
                result[:hour] = e[:p] == null ? null : e[:h];
                result[:kind] = kind;
                result[:whenLabel] = kind;
                var ahead = t == null ? 0 : Math.floor(t / 3600.0);
                result[:when] = ahead < 1 ? "now" : "in " + ahead.format("%d") + "h";
                return result;
            }
        }

        // 4) Nothing crosses the threshold in the window: the highest chance of the window
        // answers "do I need the umbrella?", and no hour belongs to it. The slot still has to
        // name something: the sky the observation describes, or, when that observation may not
        // speak (stale, or contradicting itself), the sky of the nearest hour, which is a
        // forecast with a moment of its own. A precipitating label is never borrowed here: an
        // hour that announces rain without qualifying for its own reasons would put a kind on
        // the slot with no moment behind it.
        if (best == null) { best = firstHourKnown; }
        result[:chance] = best;
        var skyLabel = currentLabel;
        if (skyLabel == null && hours != null) {
            for (var s = 0; s < hours.size(); s += 1) {
                var near = hours[s];
                if (near == null) { continue; }
                var nearT = near[:t];
                if (nearT != null && nearT <= 0) { continue; }
                if (nearT != null && nearT > windowHours * 3600) { break; }
                var nearLabel = label(near[:c]);
                if (nearLabel != null && !isPrecipLabel(nearLabel)) {
                    skyLabel = nearLabel;
                    break;
                }
            }
        }
        result[:whenLabel] = skyLabel;

        // 5) Days can still carry the next precipitation, even when no hour does.
        if (days != null) {
            for (var d = 0; d < days.size(); d += 1) {
                var day = days[d];
                if (day == null) { continue; }
                var dt = day[:t];
                if (dt != null && dt <= 0) { continue; }
                var dkind = entryKind(day[:c], day[:p]);
                if (dkind == null) { continue; }
                result[:whenLabel] = dkind;
                // The percentage belongs to the day it announces, the way an hour owns the
                // figure beside it: the two slots describe one event, so a day that carries a
                // number replaces whatever the hours left there.
                if (day[:p] != null) { result[:chance] = day[:p]; }
                var ddays = dt == null ? 1 : Math.round(dt / 86400.0);
                if (ddays < 1) { ddays = 1; }
                result[:when] = "in " + ddays.format("%d") + "d";
                return result;
            }
        }
        // 6) Only the days were known: their chance is still better than nothing.
        if (!scanned && days != null) {
            for (var j = 0; j < days.size(); j += 1) {
                if (days[j] != null && days[j][:p] != null) {
                    result[:chance] = days[j][:p];
                    break;
                }
            }
        }
        return result;
    }

    // Short label printed on the watch. Kept to one string per kind, so the slots stay narrow.
    function label(c) {
        if (c == null) { return null; }
        // Rain and showers, including a probability of them
        if (c == Weather.CONDITION_RAIN || c == Weather.CONDITION_LIGHT_RAIN ||
            c == Weather.CONDITION_HEAVY_RAIN || c == Weather.CONDITION_SHOWERS ||
            c == Weather.CONDITION_LIGHT_SHOWERS || c == Weather.CONDITION_HEAVY_SHOWERS ||
            c == Weather.CONDITION_SCATTERED_SHOWERS || c == Weather.CONDITION_CHANCE_OF_SHOWERS ||
            c == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN ||
            c == Weather.CONDITION_UNKNOWN_PRECIPITATION) { return "Rain"; }
        if (c == Weather.CONDITION_DRIZZLE) { return "Drizzle"; }
        // Thunderstorms, including a probability of them
        if (c == Weather.CONDITION_THUNDERSTORMS || c == Weather.CONDITION_SCATTERED_THUNDERSTORMS ||
            c == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS) { return "Storm"; }
        // Severe storms: these do carry precipitation with them
        if (c == Weather.CONDITION_TORNADO || c == Weather.CONDITION_HURRICANE ||
            c == Weather.CONDITION_TROPICAL_STORM) { return "Severe"; }
        // Snow, including a probability of it
        if (c == Weather.CONDITION_SNOW || c == Weather.CONDITION_LIGHT_SNOW ||
            c == Weather.CONDITION_HEAVY_SNOW || c == Weather.CONDITION_FLURRIES ||
            c == Weather.CONDITION_CHANCE_OF_SNOW || c == Weather.CONDITION_CLOUDY_CHANCE_OF_SNOW) { return "Snow"; }
        // Mixed rain and snow
        if (c == Weather.CONDITION_SLEET || c == Weather.CONDITION_WINTRY_MIX ||
            c == Weather.CONDITION_RAIN_SNOW || c == Weather.CONDITION_LIGHT_RAIN_SNOW ||
            c == Weather.CONDITION_HEAVY_RAIN_SNOW || c == Weather.CONDITION_CHANCE_OF_RAIN_SNOW ||
            c == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN_SNOW) { return "Sleet"; }
        if (c == Weather.CONDITION_HAIL) { return "Hail"; }
        if (c == Weather.CONDITION_FREEZING_RAIN) { return "FrzRain"; }
        if (c == Weather.CONDITION_ICE || c == Weather.CONDITION_ICE_SNOW) { return "Ice"; }
        // Visibility and airborne particles: never precipitation, but the wearer should see them
        if (c == Weather.CONDITION_FOG || c == Weather.CONDITION_MIST) { return "Fog"; }
        if (c == Weather.CONDITION_HAZE || c == Weather.CONDITION_HAZY) { return "Haze"; }
        if (c == Weather.CONDITION_SMOKE) { return "Smoke"; }
        if (c == Weather.CONDITION_DUST || c == Weather.CONDITION_SAND ||
            c == Weather.CONDITION_SANDSTORM) { return "Dust"; }
        if (c == Weather.CONDITION_VOLCANIC_ASH) { return "Ash"; }
        // Wind: a squall is a wind gust, not precipitation
        if (c == Weather.CONDITION_WINDY || c == Weather.CONDITION_SQUALL) { return "Windy"; }
        // Sky
        if (c == Weather.CONDITION_CLOUDY || c == Weather.CONDITION_MOSTLY_CLOUDY ||
            c == Weather.CONDITION_PARTLY_CLOUDY || c == Weather.CONDITION_THIN_CLOUDS) { return "Cloudy"; }
        if (c == Weather.CONDITION_CLEAR || c == Weather.CONDITION_FAIR ||
            c == Weather.CONDITION_MOSTLY_CLEAR || c == Weather.CONDITION_PARTLY_CLEAR) { return "Clear"; }
        return "Unknown";
    }

    // Only the labels that stand for precipitation, so a forecast never announces
    // "Clear in 5h" or "Fog in 2h".
    function isPrecipLabel(label) {
        if (label == null) { return false; }
        return label.equals("Rain") || label.equals("Drizzle") || label.equals("Storm") ||
               label.equals("Severe") || label.equals("Snow") || label.equals("Sleet") ||
               label.equals("Hail") || label.equals("FrzRain") || label.equals("Ice");
    }

    // Icon index per label; the drawing code owns the shapes.
    function iconFor(label) {
        if (label == null) { return -1; }
        if (label.equals("Rain")) { return 8; }
        if (label.equals("Drizzle")) { return 62; }
        if (label.equals("Storm")) { return 56; }
        if (label.equals("Severe")) { return 57; }
        if (label.equals("Snow")) { return 9; }
        if (label.equals("Sleet")) { return 10; }
        if (label.equals("Hail")) { return 11; }
        if (label.equals("FrzRain")) { return 12; }
        if (label.equals("Ice")) { return 58; }
        if (label.equals("Fog")) { return 59; }
        if (label.equals("Haze") || label.equals("Smoke") ||
            label.equals("Dust") || label.equals("Ash")) { return 60; }
        if (label.equals("Windy")) { return 19; }
        if (label.equals("Cloudy")) { return 50; }
        if (label.equals("Clear")) { return 51; }
        if (label.equals("Unknown")) { return 61; }
        return -1;
    }
}

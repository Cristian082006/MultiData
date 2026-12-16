using Toybox.Activity;
using Toybox.ActivityMonitor;
using Toybox.Application;
using Toybox.Application.WatchFaceConfig;
using Toybox.Complications;
using Toybox.Graphics;
using Toybox.Math;
using Toybox.Position;
using Toybox.SensorHistory;
using Toybox.System;
using Toybox.Time;
using Toybox.Time.Gregorian;
using Toybox.UserProfile;
using Toybox.WatchUi;
using Toybox.Weather;

class MultiDataView extends WatchUi.WatchFace {
    const APP_VERSION = "v1.27";

    // How far ahead the watch looks for the next precipitation; the likelihood thresholds
    // themselves live in WeatherClass, next to the classification they belong to.
    const PRECIP_WINDOW_HOURS = 12;

    // Data Wall palette sampled from the reference screenshot.
    const C_BG = 0x000000;
    const C_INK = 0xACA5AC;
    const C_TIME = 0xE6E1E6;
    const C_ICON = 0x525552;
    const C_DIM = 0x5A5A5A;
    const C_DIM_ICON = 0x3A3D3A;
    const C_AMBER = 0xAC7100;
    const C_AMBER_BRIGHT = 0xEEA100;
    const C_SECONDS = 0x4A95DE;
    const C_RED = 0xFF5A5F;
    const C_BLUE = 0x00A1EE;
    const C_LINE = 0x2A2E33;
    const C_LINE_DIM = 0x191C1F;
    var mEditMode = false;
    var mLowPower = false;
    var mValueFont = null;
    var mCompactFont = null;
    var mSmallFont = null;
    var mTempFont = null;
    var mTimeFont = null;
    var mWallTimeFont = null;
    var mDigitalFont = null;
    var mDateFont = null;
    var mDialFont = null;
    var mLocationFont = null;
    var mMetricFonts = null;
    var mComplicationFont = null;
    var mBaseFonts = null;
    var mBaseFontSizes = null;
    var mScaledFonts = null;
    var mCurrentScale = null;
    var mWeatherCache = null;
    var mWeatherRefreshTimer = null;
    var mHourlyForecast = null;
    var mSportTotals = null;
    var mSportTotalsTimer = null;
    var mSportTotalsDay = null;
    var mDailyForecast = null;
    var mPositionRefreshTimer = null;
    var mPositionCache = null;
    var mPositionQuality = null;
    // Last confirmed place. The label only moves after a real (>3 km) move, so a
    // noisy indoor GPS fix cannot make it jump between neighbouring villages.
    var mLocationAnchorLat = null;
    var mLocationAnchorLon = null;
    var mLocationAnchorName = null;
    var mIsSmallDevice = false;
    var mScreenScale = 1.0;
    var mConfiguredComplications = [null, null, null, null, null, null, null, null, null, null];
    var mUseConfiguredComplications = false;
    var mComplicationCallbackRegistered = false;
    var mSelectedComplicationIdentifier = null;
    var mPrecipWhen = null;
    var mPrecipLabel = null;
    var mRainAt = null;
    // Percentage and hour of the same forecast entry, so the small hour under the rain
    // chance always belongs to the percentage next to it.
    // Kind of precipitation the rain-chance slot is talking about, so its icon can follow it.
    var mRainLabel = null;
    // The single weather decision both weather slots render.
    var mWeatherDecision = null;

    function initialize(editMode) {
        WatchFace.initialize();
        mEditMode = editMode;
        var faces = ["RobotoCondensedBold", "RobotoBold", "RobotoCondensedRegular", "RobotoRegular"];
        mValueFont = Graphics.getVectorFont({:face => faces, :size => 40});
        mComplicationFont = Graphics.getVectorFont({:face => faces, :size => 48});
        mCompactFont = mValueFont;
        mSmallFont = Graphics.getVectorFont({:face => faces, :size => 34});
        mTempFont = Graphics.getVectorFont({:face => faces, :size => 70});
        mTimeFont = Graphics.getVectorFont({:face => faces, :size => 116});
        // Data Wall digital center: the time fills the whole free band.
        mWallTimeFont = Graphics.getVectorFont({:face => ["RobotoCondensedBold", "RobotoBold"], :size => 150});
        mDigitalFont = Graphics.getVectorFont({:face => ["RobotoCondensedBold", "RobotoBold"], :size => 64});
        mDateFont = Graphics.getVectorFont({:face => faces, :size => 40});
        mDialFont = Graphics.getVectorFont({:face => faces, :size => 66});
        mLocationFont = Graphics.getVectorFont({:face => faces, :size => 40});
        mMetricFonts = [
            Graphics.getVectorFont({:face => faces, :size => 40}),
            Graphics.getVectorFont({:face => faces, :size => 36}),
            Graphics.getVectorFont({:face => faces, :size => 32}),
            Graphics.getVectorFont({:face => faces, :size => 28}),
            Graphics.getVectorFont({:face => faces, :size => 24}),
            Graphics.getVectorFont({:face => faces, :size => 20}),
            Graphics.getVectorFont({:face => faces, :size => 18}),
            Graphics.getVectorFont({:face => faces, :size => 14})
        ];
        mBaseFonts = [mValueFont, mSmallFont, mTempFont, mTimeFont, mWallTimeFont, mDigitalFont, mDateFont, mDialFont, mLocationFont,
                      mComplicationFont,
                      mMetricFonts[0], mMetricFonts[1], mMetricFonts[2], mMetricFonts[3],
                      mMetricFonts[4], mMetricFonts[5], mMetricFonts[6], mMetricFonts[7]];
        mBaseFontSizes = [40, 34, 70, 116, 150, 64, 40, 66, 40, 48, 40, 36, 32, 28, 24, 20, 18, 14];
    }

    function onEnterSleep() { mLowPower = true; }
    function onExitSleep() { mLowPower = false; }

    function onUpdate(dc) {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var side = w < h ? w : h;
        mIsSmallDevice = side <= 260;
        var scale = side / 454.0;
        mScreenScale = scale;
        var drawDc = dc;
        if (scale < 0.999) {
            if (mCurrentScale == null || mCurrentScale != scale) {
                mScaledFonts = [];
                var faces = ["RobotoCondensedBold", "RobotoBold", "RobotoCondensedRegular", "RobotoRegular"];
                for (var i = 0; i < mBaseFontSizes.size(); i += 1) {
                    var scaledSize = Math.round(mBaseFontSizes[i] * scale);
                    if (scaledSize < 1) { scaledSize = 1; }
                    mScaledFonts.add(Graphics.getVectorFont({:face => faces, :size => scaledSize}));
                }
                mCurrentScale = scale;
            }
            drawDc = new ScaledWatchFaceDc(dc, scale, mBaseFonts, mScaledFonts);
            w = 454;
            h = 454;
        }
        var clock = System.getClockTime();
        var weather = getWeatherSnapshot();
        // One property read pass per frame; reused by all weather/complication slots.
        refreshOwmCache();

        if (settingNumber("style", 0) == 1) {
            drawDataWallAnalog(drawDc, clock, weather, mLowPower);
        } else {
            drawDataWallDigital(drawDc, clock, weather, mLowPower);
        }
    }

    // Called once per second on watches with partial-update support. Only the
    // small seconds area is repainted, keeping the AMOLED pixel budget low.
    function onPartialUpdate(dc) {
        if (mLowPower) { return; }
        if (settingNumber("style", 0) == 1) { return; }
        if (dc.getWidth() != 454 || dc.getHeight() != 454) { return; }
        var clock = System.getClockTime();
        var use24 = System.getDeviceSettings().is24Hour;
        dc.setColor(C_BG, C_BG);
        dc.fillRectangle(328, 176, 100, 68);
        dc.setColor(C_SECONDS, Graphics.COLOR_TRANSPARENT);
        dc.drawText(336, 204, mMetricFonts[1], clock.sec.format("%02d"),
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (!use24) {
            dc.setColor(C_ICON, Graphics.COLOR_TRANSPARENT);
            dc.drawText(336, 232, mMetricFonts[7], clock.hour < 12 ? "AM" : "PM",
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // Garmin keeps the weather snapshot in its own cache; reading it is a cheap lookup,
    // not a network call. Re-read it once a minute so a fresh observation (rain chance
    // included) shows up on the next redraw instead of minutes later. When no snapshot
    // arrived yet, retry soon instead of caching the empty result for a whole minute.
    const WEATHER_REFRESH_MS = 60000;
    const WEATHER_RETRY_MS = 5000;
    const POSITION_REFRESH_MS = 300000;
    var mWeatherUpdateTime = null;

    function refreshWeather() {
        var timer = System.getTimer();
        if (mWeatherRefreshTimer != null && timer >= mWeatherRefreshTimer) {
            var age = timer - mWeatherRefreshTimer;
            var interval = mWeatherCache == null ? WEATHER_RETRY_MS : WEATHER_REFRESH_MS;
            if (age < interval) { return; }
        }
        mWeatherCache = Weather.getCurrentConditions();
        mHourlyForecast = Weather.getHourlyForecast();
        mDailyForecast = Weather.getDailyForecast();
        if (mWeatherCache != null) { mWeatherUpdateTime = Time.now(); }
        if (mPositionRefreshTimer == null || timer < mPositionRefreshTimer || timer - mPositionRefreshTimer >= POSITION_REFRESH_MS) {
            try {
                var positionInfo = Position.getInfo();
                mPositionCache = positionInfo == null ? null : positionInfo.position;
                mPositionQuality = positionInfo == null ? null : positionInfo.accuracy;
            } catch (e) {
                mPositionCache = null;
                mPositionQuality = null;
            }
            mPositionRefreshTimer = timer;
        }
        mWeatherRefreshTimer = timer;
    }

    function getWeatherSnapshot() {
        refreshWeather();
        return mWeatherCache;
    }

    function hourlyForecast() {
        refreshWeather();
        return mHourlyForecast;
    }

    function dailyForecast() {
        refreshWeather();
        return mDailyForecast;
    }

    // Connect IQ has no "totals" API and no per-sport distance field, but the watch keeps a
    // history of the activities it recorded and UserProfile hands it to any app, watch faces
    // included. Sum today's ones locally, once every five minutes, for the two slots.
    const SPORT_TOTALS_MS = 300000;

    // Midnight of the current local day: only activities started since then count.
    function startOfToday() {
        var today = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return Gregorian.moment({:year => today.year, :month => today.month, :day => today.day,
            :hour => 0, :minute => 0, :second => 0});
    }

    function sportDistanceTotals() {
        var dayStart = startOfToday().value();
        var timer = System.getTimer();
        if (mSportTotals != null && mSportTotalsTimer != null && mSportTotalsDay == dayStart &&
            timer >= mSportTotalsTimer && timer - mSportTotalsTimer < SPORT_TOTALS_MS) {
            return mSportTotals;
        }
        var ski = null;
        var swim = null;
        try {
            var activities = UserProfile.getUserActivityHistory();
            var activity = activities == null ? null : activities.next();
            var guard = 0;
            while (activity != null && guard < 500) {
                guard += 1;
                var started = activity.startTime;
                var meters = activity.distance;
                if (started != null && started.value() >= dayStart && meters != null && meters > 0) {
                    var sport = activity.type;
                    if (sport == Activity.SPORT_SWIMMING) {
                        swim = (swim == null ? 0 : swim) + meters;
                    } else if (isSkiSport(sport)) {
                        ski = (ski == null ? 0 : ski) + meters;
                    }
                }
                activity = activities.next();
            }
        } catch (e) {
        }
        mSportTotals = {:ski => ski, :swim => swim};
        mSportTotalsDay = dayStart;
        mSportTotalsTimer = timer;
        return mSportTotals;
    }

    function isSkiSport(sport) {
        return sport == Activity.SPORT_ALPINE_SKIING || sport == Activity.SPORT_CROSS_COUNTRY_SKIING ||
            sport == Activity.SPORT_SNOWBOARDING;
    }

    // Meters as "850m" or "12.3km"; "--" when the history holds nothing for that sport today.
    function sportDistanceText(meters) {
        if (meters == null || meters <= 0) { return "--"; }
        if (meters < 1000) { return meters.format("%d") + "m"; }
        return (meters / 1000.0).format("%.1f") + "km";
    }

    // Rain chance for the slot. When there is no percentage at all, name the sky instead of a
    // bare "--%", but only with what the observation is still allowed to say: a stale one that
    // spoke of precipitation may describe a shower that is already over, so it names nothing.
    function rainChanceText() {
        var decision = mWeatherDecision;
        var chance = decision == null ? null : decision[:chance];
        if (chance != null) { return chance.format("%d") + "%"; }
        var label = decision == null ? null : decision[:currentLabel];
        return label == null ? "--%" : label;
    }

    function weatherUpdateText() {
        // Show when Garmin's observation was taken: that is what tells the wearer
        // whether the numbers on screen are current.
        var moment = mWeatherUpdateTime;
        if (mWeatherCache != null && mWeatherCache.observationTime != null) { moment = mWeatherCache.observationTime; }
        if (moment == null) { return null; }
        var i = Gregorian.info(moment, Time.FORMAT_SHORT);
        return "upd " + i.hour.format("%02d") + ":" + i.min.format("%02d");
    }



    function bodyBatteryText() {
        try {
            var it = SensorHistory.getBodyBatteryHistory({:period => 20, :order => SensorHistory.ORDER_NEWEST_FIRST});
            var sample = it.next();
            if (sample == null) { return "--"; }
            return value(sample.data, "--");
        } catch (e) {
            return "--";
        }
    }

    function notificationCountText() {
        try {
            var id = new Complications.Id(Complications.COMPLICATION_TYPE_NOTIFICATION_COUNT);
            var data = Complications.getComplication(id);
            if (data == null || data.value == null) { return "0"; }
            return data.value.toString();
        } catch (e) {
            return "--";
        }
    }

    function spo2Text() {
        try {
            var it = SensorHistory.getOxygenSaturationHistory({:period => 20, :order => SensorHistory.ORDER_NEWEST_FIRST});
            var sample = it.next();
            if (sample == null) { return "--%"; }
            return value(sample.data, "--") + "%";
        } catch (e) {
            return "--%";
        }
    }


    function vo2maxText() {
        var profile = null;
        try {
            profile = UserProfile.getProfile();
        } catch (e) {
            return "--";
        }
        if (profile == null) { return "--"; }
        var v = profile.vo2maxRunning;
        if (v == null) { v = profile.vo2maxCycling; }
        return v == null ? "--" : v.format("%d");
    }

    // Every Garmin Weather condition gets a short label; the meaning itself lives in
    // WeatherClass, which all the weather slots share.
    function weatherConditionLabel(c) {
        return WeatherClass.label(c);
    }

    function precipForecastInfo() {
        var decision = mWeatherDecision == null ? weatherDecision() : mWeatherDecision;
        var whenLabel = decision[:whenLabel];
        return {:label => whenLabel == null ? "--" : whenLabel, :when => decision[:when]};
    }

    function rainAtLabel() {
        if (mRainAt == null || mRainAt.equals("--:--")) { return null; }
        return mRainAt;
    }

    // The small text that belongs to the rain-chance percentage: the hour of the same
    // forecast entry, or the word for a percentage that is about this moment ("now") or the
    // next few hours ("soon"), since neither of those has an hour to print. "--:--" only when
    // nothing at all is known.
    function rainAtText(decision) {
        if (decision == null) { return "--:--"; }
        var hour = decision[:hour];
        if (hour != null) { return hour; }
        var when = decision[:when];
        if (when != null && (when.equals("now") || when.equals("soon"))) { return when; }
        return "--:--";
    }

    function precipIconKind(label) {
        return WeatherClass.iconFor(label);
    }

    // Icon of the rain-chance slot. Both weather slots read the same decision, so the
    // percentage and the precipitation forecast can never show different kinds, and a snow
    // or ice chance never sits behind an umbrella or a storm bolt.
    function chanceIcon(fallbackIcon) {
        if (mRainLabel != null) {
            var rainKind = precipIconKind(mRainLabel);
            if (rainKind >= 0) { return rainKind; }
        }
        if (mPrecipLabel != null && WeatherClass.isPrecipLabel(mPrecipLabel)) {
            var forecastKind = precipIconKind(mPrecipLabel);
            if (forecastKind >= 0) { return forecastKind; }
        }
        return fallbackIcon;
    }

    function complicationIcon(metricIndex, icon) {
        if (metricIndex == 32) { return -1; } // VO2max: value + small label, no icon
        if (metricIndex == 8) { return chanceIcon(icon); }
        if (metricIndex == 33 && mPrecipLabel != null) {
            var k = precipIconKind(mPrecipLabel);
            if (k >= 0) { return k; }
            return 14; // "None"/"--": plain cloud, no drops
        }
        return icon;
    }

    function complicationSubtitle(metricIndex) {
        // Only the precipitation forecast carries a secondary line ("in 5h", "in 2z", "acum").
        if (metricIndex == 33 && mPrecipWhen != null) { return mPrecipWhen; }
        if (metricIndex == 8) { return rainAtLabel(); }
        if (metricIndex == 47) { return "TMR"; }
        if (metricIndex == 32) { return "vo2max"; }
        return null;
    }

    // Where a slot's secondary text goes: 0 on its own line under the value (default),
    // 1 after the value (the rain-chance hour), -1 in front of it ("tmr").
    function subtitlePlaceFor(metricIndex) {
        if (metricIndex == 8) { return 1; }
        if (metricIndex == 47) { return -1; }
        return 0;
    }

    // The text in front of a value ("TMR") is a step larger than the small text after it,
    // so it reads as part of the value instead of as a footnote.
    function subtitleFontFor(place) {
        return place < 0 ? mMetricFonts[4] : mMetricFonts[7];
    }

    function complicationText(metricIndex, text) {
        // "None"/"--" precip: show only the plain cloud icon, no text.
        if (metricIndex == 33 && (mPrecipLabel != null && (mPrecipLabel.equals("None") || mPrecipLabel.equals("--")))) { return ""; }
        return text;
    }

    // Keep an overlong complication inside its own lane: shift it right/left so it
    // does not cross into the neighbouring slot (bounds = [minLeft, maxRight]).
    function clampGroupLeft(center, groupWidth, bounds) {
        var groupLeft = center - groupWidth / 2;
        if (bounds != null) {
            if (groupLeft + groupWidth > bounds[1]) { groupLeft = bounds[1] - groupWidth; }
            if (groupLeft < bounds[0]) { groupLeft = bounds[0]; }
        }
        return groupLeft;
    }


    function weekOfYearText() {
        var info = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
        var y = info.year;
        if ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0) { days[1] = 29; }
        var doy = info.day;
        for (var m = 0; m < info.month - 1; m += 1) { doy += days[m]; }
        var week = Math.floor(doy / 7.0) + 1;
        return "CW" + week.format("%02d");
    }

    function drawDialNumbers(dc, cx, cy, color, digitalMode) {
        var numbers = ["12", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11"];
        // Push the numerals to the display edge: center radius minus half the font size.
        var radius = cx - 33;
        for (var i = 0; i < numbers.size(); i += 1) {
            // 3 is replaced by the date box; in digital mode 9 is left out so the time can hug the left edge.
            if (i == 3 || (digitalMode && i == 9)) { continue; }
            var angle = (i * 30 - 90) * Math.PI / 180.0;
            var x = cx + Math.cos(angle) * radius;
            var y = cy + Math.sin(angle) * radius;
            drawText(dc, x, y, numbers[i], mDialFont, color);
        }
    }


    function metricIcons() {
        // câte o iconiță unică per metrică (33 = dinamic 8-12/14, 32 = fără icon)
        return [0, 1, 5, 4, 7, 6, 17, 18, 14, 19, 16, 13, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 2, 31, 3, 32, 33, 34, 35, 15, 36, -1, 14, 37, 38, 38];
    }

    function buildMetricValues() {
        mWeatherDecision = weatherDecision();
        var precipInfo = precipForecastInfo();
        mPrecipWhen = precipInfo[:when];
        mPrecipLabel = precipInfo[:label];
        mRainAt = rainAtText(mWeatherDecision);
        mRainLabel = mWeatherDecision[:kind];
        var monitor = ActivityMonitor.getInfo();
        var heartRate = latestHeartRate();
        var altitude = latestElevation();
        var stats = System.getSystemStats();
        var activeMinutes = monitor.activeMinutesWeek;
        var weeklyMinutes = (activeMinutes == null || activeMinutes.total == null) ? "--m" : activeMinutes.total.format("%d") + "m";
        var forecast = dailyForecast();
        var low = forecast != null && forecast.size() > 0 && forecast[0] != null ? forecast[0].lowTemperature : null;
        var high = forecast != null && forecast.size() > 0 && forecast[0] != null ? forecast[0].highTemperature : null;
        var current = getWeatherSnapshot();
        if (low == null && current != null) { low = current.lowTemperature; }
        if (high == null && current != null) { high = current.highTemperature; }
        var wind = current == null ? null : current.windSpeed;
        var owmTemp = null, owmHum = null, owmWindKmh = null;
        if (useOwm()) {
            owmTemp = owmProp("owmTemp");
            owmHum = owmProp("owmHumidity");
            owmWindKmh = owmProp("owmWind");
            var owmWind = owmWindKmh == null ? null : owmWindKmh.toNumber();
            if (owmWind != null) { wind = owmWind / 3.6; }
        }
        var pressure = current == null ? null : current.pressure;
        var uv = current == null ? null : current.uvIndex;
        var cloud = current == null ? null : current.cloudCover;
        var values = [grouped(monitor.steps), value(heartRate, "--") + "bpm", altitude == null ? "--" : altitude.format("%d") + "m", grouped(activeCalories(monitor.calories)), weeklyMinutes, (stats.battery == null ? "--" : stats.battery.format("%d")) + "%", value(useOwm() && owmTemp != null ? owmTemp.toNumber() : (current == null ? null : current.temperature), "--") + "°", value(low, "--") + "/" + value(high, "--") + "°", rainChanceText(), wind == null ? "--km/h" : (wind * 3.6).format("%d") + "km/h", value(useOwm() && owmHum != null ? owmHum.toNumber() : (current == null ? null : current.relativeHumidity), "--") + "%", dayOfWeekText(), value(monitor.calories, "--") + "kcal", distanceText(monitor.distance), value(monitor.floorsClimbed, "--"), value(monitor.floorsClimbedGoal, "--"), (monitor.activeMinutesDay == null || monitor.activeMinutesDay.total == null) ? "--m" : monitor.activeMinutesDay.total.format("%d") + "m", "--", value(monitor.respirationRate, "--") + "br", value(monitor.stressScore, "--"), recoveryText(monitor.timeToRecovery), value(current == null ? null : current.feelsLikeTemperature, "--") + "°", value(current == null ? null : current.dewPoint, "--") + "°", value(uv, "--") + " UV", pressure == null ? "--hPa" : ((pressure > 2000 ? pressure / 100 : pressure).format("%d")) + "hPa", value(cloud, "--") + "%", value(current == null ? null : current.windBearing, "--") + "°", value(monitor.stepGoal, "--"), value(monitor.floorsDescended, "--"), value(monitor.metersClimbed, "--") + "m",
            bodyBatteryText(),
            spo2Text(),
            vo2maxText(),
            precipInfo[:label],
            weekOfYearText(),
            nextEventText(),
            notificationCountText()];
        return values;
    }

    // ActivityMonitor.Info.distance is reported in centimeters.
    function distanceText(cm) {
        if (cm == null) { return "--km"; }
        if (cm < 100000) { return (cm / 100).format("%d") + "m"; }
        return (cm / 100000.0).format("%.1f") + "km";
    }

    function dayOfWeekText() {
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return info.day_of_week.substring(0, 3).toUpper();
    }

    function nextEventText() {
        try {
            var id = new Complications.Id(Complications.COMPLICATION_TYPE_CALENDAR_EVENTS);
            var data = Complications.getComplication(id);
            if (data != null && data.value != null) {
                var v = data.value;
                if (v instanceof Time.Moment) {
                    var i = Gregorian.info(v, Time.FORMAT_SHORT);
                    return i.hour.format("%02d") + ":" + i.min.format("%02d");
                }
                if (v instanceof Lang.Number) {
                    // seconds since midnight (or epoch) -> HH:MM
                    var secs = v;
                    if (secs > 86400) { secs = secs % 86400; }
                    var h = Math.floor(secs / 3600);
                    var m = Math.floor((secs - h * 3600) / 60);
                    return h.format("%02d") + ":" + m.format("%02d");
                }
                return v.toString();
            }
        } catch (e) { }
        return "--";
    }

    function recoveryText(mins) {
        if (mins == null) { return "--"; }
        if (mins > 5000) { mins = mins / 60; } // some providers send seconds
        else if (mins <= 48) { mins = mins * 60; } // some providers send hours
        if (mins >= 120) { return (mins / 60).format("%d") + "h"; }
        return mins.format("%d") + "m";
    }

    // Barometric pressure as a weather tendency symbol (level-based, no history).
    // Watch reports pascals; show the reading in hPa. A level-based "sunny/rain" guess
    // told nothing about the actual barometer, so the slot carries the number instead.
    function pressureText(pressure) {
        if (pressure == null) { return "--hPa"; }
        var p = pressure;
        if (p > 2000) { p = p / 100; } // Pa -> hPa
        return p.format("%d") + "hPa";
    }

    // Race predictions come in seconds; show them in minutes.
    function raceTimeText(v) {
        if (v == null) { return "--"; }
        var mins = Math.round(v / 60.0);
        return mins.format("%d") + "m";
    }

    function bottomSlotIndex(i) {
        var keys = ["complication1", "complication2", "complication3", "complication4", "complication5", "complication6"];
        if (mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
            var id = mConfiguredComplications[i];
            if (id != null && id.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                var mi = configuredMetricIndex(id.getType());
                if (mi >= 0) { return mi; }
            }
            // Slot untouched in the Data menu: fall back to the app's own setting.
        }
        var selected = settingNumber(keys[i], i + 1);
        if (selected == 0) { return -1; }
        var metricIndex = selected - 1;
        if (metricIndex < 0) { metricIndex = i; }
        return metricIndex;
    }

    function bottomComplicationTexts(values, icons) {
        var texts = [];
        for (var i = 0; i < 6; i += 1) {
            var mi = bottomSlotIndex(i);
            if (mi < 0) {
                if (mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
                    var t = configuredComplicationText(i, values, icons);
                    if (t != null) { texts.add(t); }
                }
                continue;
            }
            if (mi < values.size()) { texts.add(values[mi]); }
        }
        return texts;
    }

    function topComplicationTexts(values) {
        var keys = ["top1", "top2", "top3", "top4"];
        var defaults = [8, 9, 10, 11];
        var texts = [];
        for (var i = 0; i < 4; i += 1) {
            var cmi = configuredTopMetricIndex(i);
            var selected = cmi >= 0 ? cmi + 1 : settingNumber(keys[i], defaults[i]);
            if (selected == 0) { continue; }
            var mi = selected - 1;
            if (mi >= 0 && mi < values.size()) { texts.add(values[mi]); }
        }
        return texts;
    }

    function drawBottomMetrics(dc, lowPower, color, values, icons, uniformFont) {
        var centers = [136, 227, 318];
        var slotWidths = [90, 90, 90];
        var customComplications = Application.Properties.getValue("useCustomComplications") == true;
        for (var i = 0; i < 6; i += 1) {
            var cfgId = mUseConfiguredComplications && !customComplications ? mConfiguredComplications[i] : null;
            var cfgValid = cfgId != null && cfgId.getType() != Complications.COMPLICATION_TYPE_INVALID;
            if (cfgValid) {
                drawConfiguredComplication(dc, i, lowPower, color, values, icons, uniformFont);
                continue;
            }
            var metricIndex = bottomSlotIndex(i);
            if (metricIndex < 0) { continue; }
            if (metricIndex >= values.size()) { metricIndex = i; }
            var row = i < 3 ? 0 : 1;
            var center = centers[i % 3];
            var y = row == 0 ? 257 : 304;
            var bnds = center < 181 ? [4, 181] : (center < 272 ? [181, 272] : [272, 450]);
            drawPackedMetricWithFont(dc, center, y + 22, slotWidths[i % 3], complicationIcon(metricIndex, icons[metricIndex]), complicationText(metricIndex, values[metricIndex]), color, lowPower ? color : metricAccent(complicationIcon(metricIndex, icons[metricIndex])), uniformFont, complicationSubtitle(metricIndex), bnds, subtitlePlaceFor(metricIndex));
        }
        drawSelectedComplicationOutline(dc);
    }

    // Largest font that fits every given text, so all complication values share one size.

    // Text a configured system complication would show in slot `index`, for uniform sizing.
    function configuredComplicationText(index, values, icons) {
        var id = mConfiguredComplications[index];
        if (id == null || id.getType() == Complications.COMPLICATION_TYPE_INVALID) { return null; }
        var metricIndex = configuredMetricIndex(id.getType());
        if (metricIndex >= 0 && metricIndex < values.size()) { return values[metricIndex]; }
        var data = null;
        try {
            data = Complications.getComplication(id);
        } catch (e) {
            return null;
        }
        if (data == null) { return null; }
        var valueText = data.value == null ? "" : data.value.toString();
        var unit = complicationUnit(data.unit);
        if (valueText.length() > 0 && unit.length() > 0) { valueText += unit; }
        if (valueText.length() == 0) { valueText = "--"; }
        return valueText;
    }

    function drawSelectedComplicationOutline(dc) {
        if (mSelectedComplicationIdentifier == null) { return; }
        var index = mSelectedComplicationIdentifier - 1;
        if (index < 0 || index >= 10) { return; }
        // Same bounds as the complication drawable, so the outline always encloses the content.
        var b = complicationBounds(index);
        var left = b[0] / mScreenScale;
        var top = b[1] / mScreenScale;
        var w = b[2] / mScreenScale;
        var h = b[3] / mScreenScale;
        dc.setColor(0xFFD34E, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(left, top, w, h, 6);
        dc.drawRoundedRectangle(left + 2, top + 2, w - 4, h - 4, 4);
    }



    function drawConfiguredComplication(dc, index, lowPower, color, values, icons, uniformFont) {
        var id = mConfiguredComplications[index];
        if (id == null || id.getType() == Complications.COMPLICATION_TYPE_INVALID) { return; }
        var data = null;
        try {
            data = Complications.getComplication(id);
        } catch (e) {
            return;
        }
        if (data == null) { return; }
        var type = id.getType();
        var metricIndex = configuredMetricIndex(type);
        if (metricIndex >= 0 && metricIndex < values.size()) {
            var centerX = [136, 227, 318][index % 3];
            var centerY = index < 3 ? 279 : 326;
            // VO2max run and bike have different values: take the complication's own value.
            var text = complicationText(metricIndex, values[metricIndex]);
            if (metricIndex == 32 && data.value != null) { text = data.value.toString(); }
            var bnds = centerX < 181 ? [4, 181] : (centerX < 272 ? [181, 272] : [272, 450]);
            drawPackedMetricWithFont(dc, centerX, centerY, 86, complicationIcon(metricIndex, icons[metricIndex]), text, color,
                lowPower ? color : metricAccent(complicationIcon(metricIndex, icons[metricIndex])), uniformFont, complicationSubtitle(metricIndex), bnds, subtitlePlaceFor(metricIndex));
            return;
        }
        var value = data.value;
        var valueText = value == null ? "" : value.toString();
        if (type == 27 /* RACE_PREDICTOR_5K */ || type == 28 /* RACE_PREDICTOR_10K */ ||
            type == 29 /* RACE_PREDICTOR_HALF_MARATHON */ || type == 30 /* RACE_PREDICTOR_MARATHON */) {
            valueText = raceTimeText(value); // seconds -> minutes
        } else if (type == 19 /* WEEKLY_RUN_DISTANCE */ || type == 20 /* WEEKLY_BIKE_DISTANCE */) {
            valueText = value == null ? "--" : (value / 1000.0).format("%.1f") + "km";
        } else if (type == Complications.COMPLICATION_TYPE_RECOVERY_TIME) {
            valueText = recoveryText(value);
        } else {
            var unit = complicationUnit(data.unit);
            if (valueText.length() > 0 && unit.length() > 0) { valueText += unit; }
        }
        if (valueText.length() == 0) { valueText = "--"; }
        var label = data.shortLabel;
        if (label == null || label.length() == 0) { label = data.longLabel; }
        var centerX = [136, 227, 318][index % 3];
        var centerY = index < 3 ? 279 : 326;
        var valueFont = fitTextFont(dc, valueText, 80, uniformFont);
        drawText(dc, centerX, centerY - 6, valueText, valueFont, lowPower ? color : Graphics.COLOR_WHITE);
        if (label != null && label.length() > 0 && label != valueText) {
            var labelFont = fitTextFont(dc, label, 80, mMetricFonts[6]);
            drawText(dc, centerX, centerY + 15, label, labelFont, lowPower ? color : Graphics.COLOR_WHITE);
        }
    }

    // Prefer values from the same device APIs used by the on-watch complication menu.
    function configuredMetricIndex(type) {
        if (type == Complications.COMPLICATION_TYPE_BATTERY) { return 5; }
        if (type == Complications.COMPLICATION_TYPE_STEPS) { return 0; }
        if (type == Complications.COMPLICATION_TYPE_HEART_RATE) { return 1; }
        if (type == Complications.COMPLICATION_TYPE_ALTITUDE) { return 2; }
        if (type == Complications.COMPLICATION_TYPE_CALORIES) { return 3; }
        if (type == Complications.COMPLICATION_TYPE_INTENSITY_MINUTES) { return 4; }
        if (type == Complications.COMPLICATION_TYPE_FLOORS_CLIMBED) { return 14; }
        if (type == Complications.COMPLICATION_TYPE_WHEELCHAIR_PUSHES) { return 14; }
        if (type == Complications.COMPLICATION_TYPE_RECOVERY_TIME) { return 20; }
        if (type == Complications.COMPLICATION_TYPE_STRESS) { return 19; }
        if (type == Complications.COMPLICATION_TYPE_RESPIRATION_RATE) { return 18; }
        if (type == Complications.COMPLICATION_TYPE_SEA_LEVEL_PRESSURE) { return 24; }
        if (type == Complications.COMPLICATION_TYPE_CURRENT_TEMPERATURE) { return 6; }
        if (type == Complications.COMPLICATION_TYPE_CURRENT_WEATHER) { return 6; }
        if (type == Complications.COMPLICATION_TYPE_HIGH_LOW_TEMPERATURE) { return 7; }
        if (type == Complications.COMPLICATION_TYPE_BODY_BATTERY) { return 30; }
        if (type == Complications.COMPLICATION_TYPE_PULSE_OX) { return 31; }
        if (type == Complications.COMPLICATION_TYPE_VO2MAX_RUN) { return 32; }
        if (type == Complications.COMPLICATION_TYPE_VO2MAX_BIKE) { return 32; }
        if (type == Complications.COMPLICATION_TYPE_DATE) { return 34; }
        if (type == Complications.COMPLICATION_TYPE_WEEKDAY_MONTHDAY) { return 11; }
        if (type == Complications.COMPLICATION_TYPE_CALENDAR_EVENTS) { return 35; }
        if (type == Complications.COMPLICATION_TYPE_NOTIFICATION_COUNT) { return 36; }
        return -1;
    }

    function complicationUnit(unit) {
        if (unit == null) { return ""; }
        if (unit instanceof Lang.String) { return " " + unit; }
        if (unit == Complications.UNIT_DISTANCE) { return "m"; }
        if (unit == Complications.UNIT_ELEVATION) { return "m"; }
        if (unit == Complications.UNIT_HEIGHT) { return "m"; }
        if (unit == Complications.UNIT_SPEED) { return "m/s"; }
        if (unit == Complications.UNIT_TEMPERATURE) { return "°"; }
        if (unit == Complications.UNIT_WEIGHT) { return "g"; }
        return "";
    }

    function complicationBounds(index) {
        if (index >= 6) {
            var topCenters = [142, 312];
            var topY = index < 8 ? 166 : 200;
            var left = (topCenters[(index - 6) % 2] - 65) * mScreenScale;
            // Content is vertically centered at topY (value) with the subtitle at topY+16,
            // so start the box high enough to enclose the full digit height.
            var y = (topY - 26) * mScreenScale;
            return [left, y, 130 * mScreenScale, 64 * mScreenScale];
        }
        var centerX = [136, 227, 318][index % 3];
        var top = index < 3 ? 257 : 304;
        var left = (centerX - 50) * mScreenScale;
        var y = (top - 10) * mScreenScale;
        var width = 100 * mScreenScale;
        var height = 64 * mScreenScale;
        return [left, y, width, height];
    }



    function drawBottomLocation(dc, weather, lowPower, color) {
        var place = weatherLocation(weather);
        var iconColor = lowPower ? color : 0xD5DCE1;
        var slotWidth = 180;
        var iconWidth = 24;
        var gap = 5;
        var selectedFont = fitTextFont(dc, place, slotWidth - iconWidth - gap, mLocationFont);
        var textWidth = dc.getTextWidthInPixels(place, selectedFont);
        var groupWidth = iconWidth + gap + textWidth;
        var groupLeft = 227 - groupWidth / 2;
        drawLocationIcon(dc, groupLeft + iconWidth / 2, 385, iconColor);
        dc.setColor(iconColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(groupLeft + iconWidth + gap, 385, selectedFont, place, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function metricAccent(icon) {
        if (icon == 0 || icon == 4) { return 0xFFB04B; }
        if (icon == 1) { return 0xFF6E73; }
        if (icon == 5) { return 0xA8DDEB; }
        if (icon == 6) { return 0x70D9A0; }
        if (icon == 9) { return 0xCFE8FF; } // snow
        if (icon >= 8 && icon <= 12) { return 0x6FB7E8; }
        if (icon == 56) { return 0xCFE8FF; }
        return 0xD6B641;
    }

    function configuredTopMetricIndex(i) {
        if (mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
            var id = mConfiguredComplications[6 + i];
            if (id != null && id.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                var mi = configuredMetricIndex(id.getType());
                if (mi >= 0) { return mi; }
            }
        }
        return -1;
    }

    function drawWeatherDetails(dc, weather, lowPower, color, values, icons, uniformFont) {
        var keys = ["top1", "top2", "top3", "top4"];
        var defaults = [8, 9, 10, 11];
        var positions = [[142, 166], [312, 166], [142, 200], [312, 200]];
        for (var i = 0; i < 4; i += 1) {
            var px = positions[i][0];
            var py = positions[i][1];
            // Same precedence as the bottom slots: a valid Data-menu selection wins;
            // an untouched (Invalid) slot falls back to the app setting.
            var cmi = configuredTopMetricIndex(i);
            if (cmi < 0 && mUseConfiguredComplications && Application.Properties.getValue("useCustomComplications") != true) {
                var cid = mConfiguredComplications[6 + i];
                if (cid != null && cid.getType() != Complications.COMPLICATION_TYPE_INVALID) {
                    drawConfiguredTopGeneric(dc, px, py, cid, color, lowPower, uniformFont);
                    continue;
                }
            }
            var selected = cmi >= 0 ? cmi + 1 : settingNumber(keys[i], defaults[i]);
            if (selected == 0) { continue; }
            var mi = selected - 1;
            if (mi < 0 || mi >= values.size()) { continue; }
            var tb = px < 227 ? [4, 227] : [227, 450];
            drawPackedWeatherDetail(dc, px, py, 126, complicationIcon(mi, icons[mi]), complicationText(mi, values[mi]), color, lowPower ? color : metricAccent(complicationIcon(mi, icons[mi])), uniformFont, complicationSubtitle(mi), tb, subtitlePlaceFor(mi));
        }
    }

    // Generic rendering for a top slot set in the Data menu to a type without a metric mapping.
    function drawConfiguredTopGeneric(dc, cx, cy, id, color, lowPower, uniformFont) {
        var data = null;
        try {
            data = Complications.getComplication(id);
        } catch (e) {
            return;
        }
        if (data == null) { return; }
        var valueText = data.value == null ? "--" : data.value.toString();
        var unit = complicationUnit(data.unit);
        if (valueText != "--" && unit.length() > 0) { valueText += unit; }
        var type = id.getType();
        if (type == 27 /* RACE_PREDICTOR_5K */ || type == 28 /* RACE_PREDICTOR_10K */ ||
            type == 29 /* RACE_PREDICTOR_HALF_MARATHON */ || type == 30 /* RACE_PREDICTOR_MARATHON */) {
            valueText = raceTimeText(data.value);
        } else if (type == 19 /* WEEKLY_RUN_DISTANCE */ || type == 20 /* WEEKLY_BIKE_DISTANCE */) {
            valueText = data.value == null ? "--" : (data.value / 1000.0).format("%.1f") + "km";
        } else if (type == Complications.COMPLICATION_TYPE_RECOVERY_TIME) {
            valueText = recoveryText(data.value);
        }
        var font = fitTextFont(dc, valueText, 110, uniformFont);
        dc.setColor(lowPower ? color : Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, cy, font, valueText, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawPackedWeatherDetail(dc, center, y, slotWidth, kind, text, color, iconColor, uniformFont, subtitle, bounds, subtitlePlace) {
        var iconWidth = kind >= 0 ? 14 : 0;
        var gap = iconWidth > 0 ? 2 : 0;
        var smallGap = subtitle != null && subtitlePlace != 0 ? 3 : 0;
        var smallFont = subtitleFontFor(subtitlePlace);
        var smallWidth = smallGap > 0 ? dc.getTextWidthInPixels(subtitle, smallFont) + smallGap : 0;
        var beforeWidth = subtitlePlace < 0 ? smallWidth : 0;
        var afterWidth = subtitlePlace > 0 ? smallWidth : 0;
        var selectedFont = uniformFont;
        var textWidth = dc.getTextWidthInPixels(text, selectedFont);
        var groupWidth = iconWidth + gap + beforeWidth + textWidth + afterWidth;
        var groupLeft = clampGroupLeft(center, groupWidth, bounds);
        if (kind >= 0) { drawMetricIcon(dc, kind, groupLeft + iconWidth / 2, y, iconColor); }
        var valueLeft = groupLeft + iconWidth + gap + beforeWidth;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(valueLeft, y, selectedFont, text, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (subtitle != null) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            var subtitleX = valueLeft;
            var subtitleY = y + 16;
            if (subtitlePlace > 0) {
                subtitleX = valueLeft + textWidth + smallGap;
                subtitleY = y;
            } else if (subtitlePlace < 0) {
                // The room was reserved before the value: draw it there, not over the digits.
                subtitleX = groupLeft + iconWidth + gap;
                subtitleY = y;
            }
            dc.drawText(subtitleX, subtitleY, smallFont, subtitle, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    function drawNextSunEvent(dc, weather, lowPower, color) {
        var solar = nextSunEvent(weather);
        var iconColor = lowPower ? color : 0xD6B641;
        drawPackedMetricWithFont(dc, 227, 92, 256, solar[:sunrise] ? 2 : 3, solar[:time], color, iconColor, mValueFont, null, null, 0);
    }

    function drawWeatherCenter(dc, cx, cy, weather, lowPower, textColor, accent) {
        var owmT = useOwm() ? owmProp("owmTemp") : null;
        var temperature = value(owmT != null ? owmT.toNumber() : (weather == null ? null : weather.temperature), "--") + "°";
        var iconWidth = 64;
        var gap = 9;
        var textFont = fitTextFont(dc, temperature, 300 - iconWidth - gap, mTempFont);
        var textWidth = dc.getTextWidthInPixels(temperature, textFont);
        var groupWidth = iconWidth + gap + textWidth;
        var groupLeft = cx - groupWidth / 2;
        var iconX = groupLeft + iconWidth / 2;
        if (lowPower) { drawAodWeatherIcon(dc, iconX, cy - 5, textColor, weather); }
        else { drawWeatherIcon(dc, iconX, cy - 5, weather); }
        dc.setColor(textColor, Graphics.COLOR_TRANSPARENT);
        dc.drawText(groupLeft + iconWidth + gap, cy - 10, textFont, temperature, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        var upd = weatherUpdateText();
        if (upd != null) {
            dc.setColor(lowPower ? textColor : 0x8A9099, Graphics.COLOR_TRANSPARENT);
            dc.drawText(groupLeft + iconWidth + gap + textWidth / 2, cy + 16, mMetricFonts[7], upd, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    function drawCenteredFitText(dc, x, y, text, preferredFont, maxWidth, color) {
        var selectedFont = fitTextFont(dc, text, maxWidth, preferredFont);
        drawText(dc, x, y, text, selectedFont, color);
    }

    function drawDateBox(dc, lowPower, ink, accent, left) {
        var top = 223;
        var width = 170;
        var height = 34;
        var frame = lowPower ? 0x55595D : 0x858A8F;
        dc.setColor(frame, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(left, top, width, height);
        var dateInfo = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var weekday = dateInfo.day_of_week.substring(0, 2).toUpper();
        var dateText = weekday + " " + dateInfo.day.format("%02d") + " " + dateInfo.month.toUpper();
        drawCenteredFitText(dc, left + width / 2, top + height / 2, dateText, mValueFont, width - 6, lowPower ? ink : accent);
    }

    function fitTextFont(dc, text, maxWidth, preferredFont) {
        if (preferredFont != null && dc.getTextWidthInPixels(text, preferredFont) <= maxWidth) { return preferredFont; }
        for (var i = 0; i < mMetricFonts.size(); i += 1) {
            var candidate = mMetricFonts[i];
            if (dc.getTextWidthInPixels(text, candidate) <= maxWidth) { return candidate; }
        }
        return mMetricFonts[mMetricFonts.size() - 1];
    }



    function currentDateLine() {
        var dateInfo = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        return dateInfo.day.format("%02d") + " " + dateInfo.day_of_week + " " + dateInfo.month;
    }

    function drawAodWeatherIcon(dc, x, y, color, weather) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var condition = weather == null ? Weather.CONDITION_UNKNOWN : weather.condition;
        var night = isNightAt(weather);
        var sunny = condition == Weather.CONDITION_CLEAR || condition == Weather.CONDITION_MOSTLY_CLEAR || condition == Weather.CONDITION_FAIR;
        var storm = condition == Weather.CONDITION_THUNDERSTORMS || condition == Weather.CONDITION_SCATTERED_THUNDERSTORMS || condition == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS;
        if (sunny && !night) {
            dc.drawCircle(x, y, 9);
            dc.drawLine(x, y - 15, x, y - 11);
            dc.drawLine(x, y + 11, x, y + 15);
            dc.drawLine(x - 15, y, x - 11, y);
            dc.drawLine(x + 11, y, x + 15, y);
        } else {
            if (night) {
                dc.drawCircle(x + 7, y - 9, 7);
                dc.drawLine(x + 7, y - 18, x + 7, y - 15);
                dc.drawLine(x + 14, y - 9, x + 17, y - 9);
            }
            if (!sunny || !night) {
            dc.drawCircle(x - 7, y, 7);
            dc.drawCircle(x, y - 4, 9);
            dc.drawCircle(x + 8, y + 1, 6);
            dc.drawLine(x - 13, y + 5, x + 14, y + 5);
            if (isRainCondition(condition) || storm) {
                dc.drawLine(x - 7, y + 9, x - 9, y + 14);
                dc.drawLine(x + 2, y + 9, x, y + 14);
            } else if (isSnowCondition(condition)) {
                drawSnowflake(dc, x - 6, y + 14);
                drawSnowflake(dc, x + 6, y + 14);
            } else if (condition == Weather.CONDITION_FOG || condition == Weather.CONDITION_MIST || condition == Weather.CONDITION_HAZE || condition == Weather.CONDITION_HAZY) {
                dc.drawLine(x - 12, y + 11, x + 12, y + 11);
                dc.drawLine(x - 9, y + 16, x + 9, y + 16);
            }
            if (storm) {
                dc.drawLine(x + 5, y + 7, x, y + 14);
                dc.drawLine(x, y + 14, x + 4, y + 14);
                dc.drawLine(x + 4, y + 14, x + 1, y + 19);
            }
            }
        }
    }

    // OpenWeatherMap data fetched by the background service and stored in properties.
    // Reading app properties is relatively slow on a real device and onUpdate()
    // evaluates this many times per frame (including always-on redraws), so the
    // values are read once per frame and reused by every complication slot.
    var mOwmLoaded = false;
    var mOwmEnabled = false;
    var mOwmValues = null;

    function refreshOwmCache() {
        mOwmLoaded = true;
        mOwmEnabled = false;
        mOwmValues = null;
        if (Application.Properties.getValue("weatherSource") != 1) { return; }
        var values = {};
        var keys = ["owmTemp", "owmHumidity", "owmWind", "owmPlace", "owmUpdated"];
        for (var i = 0; i < keys.size(); i += 1) {
            var v = Application.Properties.getValue(keys[i]);
            if (v == null) { continue; }
            v = v.toString();
            // Unset string properties come back as "" (not null), so treat blanks as missing.
            if (v.length() > 0) { values[keys[i]] = v; }
        }
        if (values["owmTemp"] == null) { return; }
        // Data older than a few hours is ignored so a failed refresh falls back to Garmin.
        var updated = values["owmUpdated"];
        var seconds = updated == null ? null : updated.toNumber();
        if (seconds != null && Time.now().value() - seconds > 3 * 60 * 60) { return; }
        mOwmValues = values;
        mOwmEnabled = true;
    }

    function useOwm() {
        if (!mOwmLoaded) { refreshOwmCache(); }
        return mOwmEnabled;
    }
    function owmProp(key) {
        if (!mOwmLoaded) { refreshOwmCache(); }
        return mOwmValues == null ? null : mOwmValues[key];
    }

    function weatherLocation(weather) {
        // OpenWeatherMap place name (synced from phone) wins when that source is selected.
        if (useOwm()) {
            var owmPlace = owmProp("owmPlace");
            if (owmPlace != null && owmPlace.length() > 0) { return owmPlace; }
        }
        // Live GPS fix first (updates continuously), weather observation position as fallback.
        var place = weather == null ? null : weather.observationLocationName;
        var hasGps = mPositionCache != null;
        var gpsGood = hasGps && (mPositionQuality == Position.QUALITY_GOOD ||
                                 mPositionQuality == Position.QUALITY_USABLE);
        var gpsTrusted = gpsGood || (hasGps && (mPositionQuality == null ||
                                                mPositionQuality == Position.QUALITY_LAST_KNOWN));

        var location = null;
        var usingWeatherFallback = false;
        if (gpsTrusted) {
            location = mPositionCache;
        } else {
            // A poor or unavailable indoor fix must not move a confirmed label.
            if (mLocationAnchorName != null) { return mLocationAnchorName; }
            location = weather == null ? null : weather.observationLocationPosition;
            usingWeatherFallback = location != null;
        }

        var degrees = location == null ? null : location.toDegrees();
        // In Romania, refine the weather position to commune level with the local UAT database.
        if (degrees != null && degrees.size() >= 2 && inRomania(degrees[0], degrees[1])) {
            // Hysteresis: jitter near the last place keeps the same label instead of
            // flipping to the next village every time the position is refreshed.
            // Use a wider radius (~6.6 km) for LAST_KNOWN (often coarse Wi-Fi/cell indoors).
            if (mLocationAnchorName != null) {
                var anchorLat = degrees[0] - mLocationAnchorLat;
                var anchorLon = (degrees[1] - mLocationAnchorLon) * 0.70;
                var threshold = gpsGood ? 0.0009 : 0.0036;
                if (anchorLat * anchorLat + anchorLon * anchorLon < threshold) {
                    return mLocationAnchorName;
                }
            }
            var city = nearestRomanianCity(degrees[0], degrees[1]);
            if (mLocDone) {
                if (city != null) {
                    // Anchor on a finished scan from a trusted GPS fix or initial weather fallback.
                    if (gpsTrusted || (usingWeatherFallback && mLocationAnchorName == null)) {
                        mLocationAnchorLat = degrees[0];
                        mLocationAnchorLon = degrees[1];
                        mLocationAnchorName = city;
                    }
                    return city;
                }
            } else if (mLocationAnchorName != null) {
                // The scan runs over several frames; keep the confirmed label
                // instead of showing the partial best (which jumps between chunks).
                return mLocationAnchorName;
            }
        }
        if (place != null && place.length() > 0) { return place; }
        if (degrees != null && degrees.size() >= 2) {
            return degrees[0].format("%.2f") + "," + degrees[1].format("%.2f");
        }
        return "NO FIX";
    }

    function inRomania(lat, lon) {
        return lat >= 43.6 && lat <= 48.3 && lon >= 20.2 && lon <= 29.8;
    }


    // Caută cea mai apropiată localitate direct în stringurile compacte din resources.
    // Scanarea e incrementală (câte un chunk per apel) și cache-uită pe poziție,
    // ca să nu depășească watchdog-ul într-un singur onUpdate.
    var mLocKeyLat = null;
    var mLocKeyLon = null;
    var mLocName = null;
    var mLocDone = false;
    var mLocChunk = 0;
    var mLocBest = 0.08;
    var mLocClosest = null;

    function nearestRomanianCity(lat, lon) {
        // Compare integer milli-degrees: numeric comparison is reliable, while
        // comparing freshly built Strings with == is not (different objects).
        var keyLat = (lat * 1000).toNumber();
        var keyLon = (lon * 1000).toNumber();
        var samePosition = mLocKeyLat != null && mLocKeyLat == keyLat && mLocKeyLon == keyLon;
        if (mLocDone && samePosition) { return mLocName; }
        if (!samePosition) {
            mLocKeyLat = keyLat;
            mLocKeyLon = keyLon;
            mLocDone = false;
            mLocChunk = 0;
            mLocBest = 0.08;
            mLocClosest = null;
        }
        var ids = [:locdata0, :locdata1, :locdata2, :locdata3, :locdata4, :locdata5, :locdata6, :locdata7,
                   :locdata8, :locdata9, :locdata10, :locdata11, :locdata12, :locdata13, :locdata14, :locdata15,
                   :locdata16, :locdata17, :locdata18, :locdata19, :locdata20, :locdata21, :locdata22, :locdata23,
                   :locdata24, :locdata25, :locdata26, :locdata27, :locdata28, :locdata29, :locdata30, :locdata31,
                   :locdata32, :locdata33, :locdata34, :locdata35, :locdata36, :locdata37];
        // A watch face only redraws about once a minute, so scanning one chunk per
        // redraw took tens of minutes to resolve. Scan as many chunks as fit in a
        // small time budget instead; the rest continues on the next redraw.
        var deadline = System.getTimer() + 150;
        while (mLocChunk < ids.size() && System.getTimer() < deadline) {
            var chunk = WatchUi.loadResource(Rez.Strings[ids[mLocChunk]]);
            mLocChunk += 1;
            if (chunk != null) {
                var rest = chunk;
                while (rest.length() > 0) {
                    var semi = rest.find(";");
                    var entry = semi == null ? rest : rest.substring(0, semi);
                    var c1 = entry.find(",");
                    if (c1 != null) {
                        var tail = entry.substring(c1 + 1, entry.length());
                        var c2 = tail.find(",");
                        if (c2 != null) {
                            var la = tail.substring(0, c2).toFloat();
                            var lo = tail.substring(c2 + 1, tail.length()).toFloat();
                            var dlat = lat - la;
                            var dlon = (lon - lo) * 0.70;
                            var score = dlat * dlat + dlon * dlon;
                            if (score < mLocBest) {
                                mLocBest = score;
                                mLocClosest = entry.substring(0, c1);
                            }
                        }
                    }
                    if (semi == null) { break; }
                    rest = rest.substring(semi + 1, rest.length());
                }
            }
        }
        if (mLocChunk >= ids.size()) {
            mLocDone = true;
            mLocName = mLocBest < 0.08 ? mLocClosest : null;
        }
        return mLocDone ? mLocName : mLocClosest;
    }

    function settingNumber(key, fallback) {
        var value = Application.Properties.getValue(key);
        return value == null ? fallback : value;
    }

    function settingBoolean(key, fallback) {
        var value = Application.Properties.getValue(key);
        return value == null ? fallback : value;
    }


    function drawDateContents(dc, color) {
        drawCalendarIcon(dc, 91, 78, color);
        drawText(dc, 117, 103, currentDateLine(), mDateFont, color);
    }

    function drawWeatherContents(dc, weather, lowPower, textColor) {
        var place = weatherLocation(weather);
        if (place.length() > 13) { place = place.substring(0, 13); }

        if (lowPower) { drawAodWeatherIcon(dc, 197, 89, textColor, weather); }
        else { drawWeatherIcon(dc, 197, 89, weather); }
        var owmT2 = useOwm() ? owmProp("owmTemp") : null;
        drawText(dc, 275, 88, value(owmT2 != null ? owmT2.toNumber() : (weather == null ? null : weather.temperature), "--") + "°C", mTempFont, textColor);
        var upd = useOwm() ? owmProp("owmUpdated") : weatherUpdateText();
        var updSeconds = upd == null ? null : upd.toNumber();
        if (updSeconds != null) {
            var t = new Time.Moment(updSeconds);
            var gi = Gregorian.info(t, Time.FORMAT_SHORT);
            upd = "upd " + gi.hour.format("%02d") + ":" + gi.min.format("%02d");
        } else {
            upd = useOwm() ? null : upd;
        }
        if (upd != null) {
            drawText(dc, 275, 112, upd, mMetricFonts[7], lowPower ? textColor : 0x8A9099);
        }
        drawLocationIcon(dc, 190, 121, textColor);
        drawText(dc, 286, 122, place, mSmallFont, textColor);

        var low = weather == null ? null : weather.lowTemperature;
        var high = weather == null ? null : weather.highTemperature;
        var days = dailyForecast();
        if (days != null && days.size() > 0 && days[0] != null) {
            if (low == null) { low = days[0].lowTemperature; }
            if (high == null) { high = days[0].highTemperature; }
        }
        var detailColor = lowPower ? textColor : 0xD5DCE1;
        drawThermometerIcon(dc, 177, 143, detailColor);
        drawText(dc, 226, 143, value(low, "--") + "°/" + value(high, "--") + "°", mSmallFont, detailColor);

        var wind = weather == null ? null : weather.windSpeed;
        var windText = wind == null ? "--" : (wind * 3.6).format("%d");
        var windColor = lowPower ? textColor : 0x72C8EF;
        drawWindIcon(dc, 277, 143, windColor);
        drawText(dc, 332, 143, windText + "km/h", mSmallFont, detailColor);

        var decision = weatherDecision();
        // The percentage and the hour both come from the shared decision, so a stale
        // observation cannot put a figure here that the slots above would not show.
        var rain = decision[:chance];
        var rainAt = rainAtText(decision);
        drawDropIcon(dc, 177, 162, windColor);
        drawText(dc, 226, 162, value(rain, "--") + "%", mSmallFont, detailColor);
        drawDropIcon(dc, 277, 162, windColor);
        drawText(dc, 332, 162, rainAt, mSmallFont, detailColor);
    }


    function drawTimeContents(dc, cx, cy, clock, color) {
        var text = clock.hour.format("%02d") + ":" + clock.min.format("%02d");
        drawText(dc, cx, cy + 1, text, mTimeFont, color);
    }


    function drawMetricValue(dc, x, y, width, height, icon, text, color, accent) {
        var iconX = x + 21;
        var iconY = y + height / 2;
        var iconColor = accent == null ? color : accent;
        drawMetricIcon(dc, icon, iconX, iconY, iconColor);
        var metricFont = width < 100 ? mCompactFont : mValueFont;
        drawText(dc, x + width * 0.70, iconY, text, metricFont, color);
    }


    function drawPackedMetricWithFont(dc, center, y, slotWidth, icon, text, color, accent, preferredFont, subtitle, bounds, subtitlePlace) {
        // Measure each changing value and fit it after the icon inside its own column.
        var iconWidth = icon >= 0 ? 14 : 0;
        var gap = iconWidth > 0 ? 2 : 0;
        var smallGap = subtitle != null && subtitlePlace != 0 ? 3 : 0;
        var smallFont = subtitleFontFor(subtitlePlace);
        var smallWidth = smallGap > 0 ? dc.getTextWidthInPixels(subtitle, smallFont) + smallGap : 0;
        var beforeWidth = subtitlePlace < 0 ? smallWidth : 0;
        var afterWidth = subtitlePlace > 0 ? smallWidth : 0;
        var selectedFont = preferredFont;
        var textWidth = dc.getTextWidthInPixels(text, selectedFont);
        var groupWidth = iconWidth + gap + beforeWidth + textWidth + afterWidth;
        var groupLeft = clampGroupLeft(center, groupWidth, bounds);
        var iconColor = accent == null ? color : accent;
        if (icon >= 0) { drawMetricIcon(dc, icon, groupLeft + iconWidth / 2, y, iconColor); }
        var valueLeft = groupLeft + iconWidth + gap + beforeWidth;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(valueLeft, y, selectedFont, text, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (subtitle != null) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            // Small text on the value's own line, in front of it ("tmr") or after it (the
            // rain-chance hour); every other subtitle keeps its own line under the value.
            var subtitleX = valueLeft;
            var subtitleY = y + 16;
            if (subtitlePlace > 0) {
                subtitleX = valueLeft + textWidth + smallGap;
                subtitleY = y;
            } else if (subtitlePlace < 0) {
                // The room was reserved before the value: draw it there, not over the digits.
                subtitleX = groupLeft + iconWidth + gap;
                subtitleY = y;
            }
            dc.drawText(subtitleX, subtitleY, smallFont, subtitle, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    function drawMetricIcon(dc, icon, iconX, iconY, iconColor) {
        if (icon == 0) { drawStepsIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 1) { drawHeartIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 2) { drawSunEventIcon(dc, iconX, iconY, true, iconColor); }
        else if (icon == 3) { drawSunEventIcon(dc, iconX, iconY, false, iconColor); }
        else if (icon == 4) { drawFlameIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 5) { drawMountainIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 6) { drawBatteryIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 7) { drawIntensityIcon(dc, iconX, iconY, iconColor); }
        else if (icon >= 8 && icon <= 12) { drawPrecipIcon(dc, iconX, iconY, icon, iconColor); }
        else if (icon == 13) { drawCalendarIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 14) { drawPrecipIcon(dc, iconX, iconY, 14, iconColor); }
        else if (icon == 15) { drawBodyBatteryIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 16) { drawDropIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 17) { drawThermoIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 18) { drawMinMaxIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 19) { drawWindIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 20) { drawCoinIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 21) { drawRouteIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 22) { drawStairsUpIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 23) { drawTargetIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 24) { drawClockIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 25) { drawMoveIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 26) { drawLungsIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 27) { drawStressIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 28) { drawMoonIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 29) { drawFeelsLikeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 30) { drawDewIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 31) { drawBarometerIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 32) { drawCompassIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 33) { drawFlagIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 34) { drawStairsDownIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 35) { drawClimbIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 36) { drawO2Icon(dc, iconX, iconY, iconColor); }
        else if (icon == 37) { drawWeekIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 38) { drawBellIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 39) { drawSkiIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 40) { drawSwimIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 41) { drawUmbrellaIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 42) { drawGlobeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 43) { drawStopwatchIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 44) { drawHourglassIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 45) { drawMoonStarIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 46) { drawEventIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 47) { drawRunnerIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 48) { drawBikeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 49) { drawTrainingStatusIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 50) { drawCloudIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 51) { drawSunRaysIcon(dc, iconX, iconY, iconColor); }
        else if (icon >= 52 && icon <= 55) { drawRaceBadgeIcon(dc, iconX, iconY, iconColor, icon); }
        else if (icon == 56) { drawLightningIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 57) { drawCycloneIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 58) { drawIceIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 59) { drawFogIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 60) { drawHazeIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 61) { drawUnknownIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 62) { drawDrizzleIcon(dc, iconX, iconY, iconColor); }
        else if (icon == 63) { drawTomorrowLowIcon(dc, iconX, iconY, iconColor); }
    }

    function drawThermoIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 3, y - 10, 6, 14, 3);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 7, 5);
        dc.fillRectangle(x - 1, y - 4, 2, 10);
    }

    function drawMinMaxIcon(dc, x, y, color) {
        drawThermoIcon(dc, x - 4, y, color);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x + 6, y + 8, x + 6, y - 8);
        dc.drawLine(x + 6, y - 8, x + 3, y - 4);
        dc.drawLine(x + 6, y - 8, x + 9, y - 4);
        dc.drawLine(x + 6, y + 8, x + 3, y + 4);
        dc.drawLine(x + 6, y + 8, x + 9, y + 4);
    }

    function drawCoinIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x + 1, y - 7], [x - 3, y - 1], [x - 6, y - 4], [x - 2, y + 2], [x + 2, y - 1], [x + 5, y - 6]]);
    }

    function drawRouteIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 9, y + 8, x - 3, y + 2);
        dc.drawLine(x - 3, y + 2, x - 3, y - 4);
        dc.drawLine(x - 3, y - 4, x + 8, y - 8);
        dc.setColor(color, color);
        dc.fillCircle(x - 9, y + 8, 2.5);
        dc.fillCircle(x + 8, y - 8, 2.5);
    }

    function drawStairsUpIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y + 8, x - 4, y + 8);
        dc.drawLine(x - 4, y + 8, x - 4, y + 2);
        dc.drawLine(x - 4, y + 2, x + 2, y + 2);
        dc.drawLine(x + 2, y + 2, x + 2, y - 4);
        dc.drawLine(x + 2, y - 4, x + 8, y - 4);
        dc.drawLine(x + 8, y - 4, x + 8, y - 10);
        dc.drawLine(x + 8, y - 10, x + 5, y - 7);
        dc.drawLine(x + 8, y - 10, x + 11, y - 7);
    }

    function drawStairsDownIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y - 8, x - 4, y - 8);
        dc.drawLine(x - 4, y - 8, x - 4, y - 2);
        dc.drawLine(x - 4, y - 2, x + 2, y - 2);
        dc.drawLine(x + 2, y - 2, x + 2, y + 4);
        dc.drawLine(x + 2, y + 4, x + 8, y + 4);
        dc.drawLine(x + 8, y + 4, x + 8, y + 10);
        dc.drawLine(x + 8, y + 10, x + 5, y + 7);
        dc.drawLine(x + 8, y + 10, x + 11, y + 7);
    }

    function drawTargetIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawCircle(x, y, 6);
        dc.setColor(color, color);
        dc.fillCircle(x, y, 2.5);
    }

    function drawClockIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x, y, x, y - 6);
        dc.drawLine(x, y, x + 5, y + 2);
    }

    function drawMoveIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 2, y - 9, 2.5);
        dc.drawLine(x - 2, y - 6, x - 2, y + 1);
        dc.drawLine(x - 2, y + 1, x - 7, y + 8);
        dc.drawLine(x - 2, y + 1, x + 3, y + 8);
        dc.drawLine(x - 2, y - 4, x + 6, y - 1);
        dc.drawLine(x - 2, y - 4, x - 8, y - 7);
    }

    function drawLungsIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 10, x, y - 4);
        dc.drawArc(x - 6, y, 7, Graphics.ARC_CLOCKWISE, 90, 270);
        dc.drawArc(x + 6, y, 7, Graphics.ARC_CLOCKWISE, 270, 90);
        dc.drawLine(x - 6, y - 3, x - 10, y + 6);
        dc.drawLine(x + 6, y - 3, x + 10, y + 6);
    }

    function drawStressIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y - 6, x - 4, y - 6);
        dc.drawLine(x - 4, y - 6, x, y);
        dc.drawLine(x, y, x + 4, y - 8);
        dc.drawLine(x + 4, y - 8, x + 10, y - 8);
        dc.drawLine(x - 10, y + 2, x - 4, y + 2);
        dc.drawLine(x - 4, y + 2, x, y + 8);
        dc.drawLine(x, y + 8, x + 4, y);
        dc.drawLine(x + 4, y, x + 10, y);
    }

    function drawMoonIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y, 9, Graphics.ARC_CLOCKWISE, 60, 300);
        dc.drawArc(x + 5, y, 7, Graphics.ARC_COUNTER_CLOCKWISE, 60, 300);
    }

    function drawFeelsLikeIcon(dc, x, y, color) {
        drawThermoIcon(dc, x - 5, y, color);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x + 6, y - 4, 2.5);
        dc.drawLine(x + 6, y - 1, x + 6, y + 5);
        dc.drawLine(x + 6, y + 5, x + 2, y + 9);
        dc.drawLine(x + 6, y + 5, x + 10, y + 9);
    }

    function drawDewIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 10, x - 6, y + 2);
        dc.drawLine(x, y - 10, x + 6, y + 2);
        dc.drawArc(x, y + 2, 6, Graphics.ARC_CLOCKWISE, 0, 180);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 3, 2);
    }

    function drawBarometerIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y + 6, 10, Graphics.ARC_CLOCKWISE, 180, 360);
        dc.drawLine(x - 10, y + 6, x + 10, y + 6);
        dc.drawLine(x, y + 6, x + 5, y - 2);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 6, 2);
    }

    function drawCompassIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x, y - 7], [x + 3, y], [x, y + 7], [x - 3, y]]);
    }

    function drawFlagIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 6, y + 10, x - 6, y - 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x - 6, y - 10], [x + 8, y - 6], [x - 6, y - 2]]);
    }

    function drawClimbIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y + 8, x - 2, y - 2);
        dc.drawLine(x - 2, y - 2, x + 3, y - 6);
        dc.drawLine(x + 3, y - 6, x + 10, y + 8);
        dc.drawLine(x + 5, y - 10, x + 5, y - 2);
        dc.drawLine(x + 5, y - 10, x + 9, y - 7);
        dc.drawLine(x + 5, y - 10, x + 1, y - 7);
    }

    function drawO2Icon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        drawDropIcon(dc, x, y + 1, color);
    }

    function drawWeekIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x - 9, y - 8, 18, 16);
        dc.drawLine(x - 9, y - 3, x + 9, y - 3);
        dc.drawLine(x - 4, y - 10, x - 4, y - 6);
        dc.drawLine(x + 4, y - 10, x + 4, y - 6);
        dc.setColor(color, color);
        dc.drawText(x, y + 4, Graphics.FONT_XTINY, "7", Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawBellIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y, 8, Graphics.ARC_CLOCKWISE, 200, 340);
        dc.drawLine(x - 8, y + 2, x + 8, y + 2);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 5, 2.5);
        dc.fillCircle(x, y - 9, 2);
    }

    // Globe: UTC time, distinct from the local-time clock.
    function drawGlobeIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x - 10, y, x + 10, y);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x - 6, y - 7, x - 6, y + 7);
        dc.drawLine(x + 6, y - 7, x + 6, y + 7);
    }

    // Stopwatch: active minutes today, distinct from the plain clock.
    function drawStopwatchIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y + 1, 9);
        dc.drawLine(x - 4, y - 10, x + 4, y - 10);
        dc.drawLine(x, y - 10, x, y - 8);
        dc.drawLine(x, y + 1, x, y - 4);
        dc.drawLine(x, y + 1, x + 4, y + 4);
    }

    // Hourglass: time left to recover.
    function drawHourglassIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 8, y - 10, x + 8, y - 10);
        dc.drawLine(x - 8, y + 10, x + 8, y + 10);
        dc.drawLine(x - 8, y - 10, x + 8, y + 10);
        dc.drawLine(x + 8, y - 10, x - 8, y + 10);
        dc.setColor(color, color);
        dc.fillPolygon([[x - 3, y + 3], [x + 3, y + 3], [x, y + 8]]);
    }

    // Crescent moon with a star: sleep score, while recovery keeps its own shape.
    function drawMoonStarIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x - 2, y + 1, 9, Graphics.ARC_CLOCKWISE, 60, 300);
        dc.drawArc(x + 4, y + 1, 7, Graphics.ARC_COUNTER_CLOCKWISE, 60, 300);
        dc.setColor(color, color);
        dc.fillPolygon([[x + 7, y - 9], [x + 8, y - 6], [x + 11, y - 5], [x + 8, y - 4],
                        [x + 7, y - 1], [x + 6, y - 4], [x + 3, y - 5], [x + 6, y - 6]]);
    }

    // Calendar with a small clock: the next event, distinct from the notifications bell.
    function drawEventIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 11, y - 10, 16, 15, 3);
        dc.drawLine(x - 10, y - 5, x + 4, y - 5);
        dc.drawLine(x - 6, y - 12, x - 6, y - 8);
        dc.drawCircle(x + 6, y + 5, 5);
        dc.drawLine(x + 6, y + 5, x + 6, y + 1);
        dc.drawLine(x + 6, y + 5, x + 9, y + 7);
    }

    // Running figure: weekly run, distinct from the plain distance route.
    function drawRunnerIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 2, y - 9, 2.5);
        dc.drawLine(x - 2, y - 6, x, y);
        dc.drawLine(x, y, x - 6, y + 9);
        dc.drawLine(x, y, x + 6, y + 5);
        dc.drawLine(x + 6, y + 5, x + 7, y + 10);
        dc.drawLine(x - 2, y - 4, x + 5, y - 1);
        dc.drawLine(x - 2, y - 4, x - 8, y - 6);
    }

    // Bicycle: weekly bike, distinct from the plain distance route.
    function drawBikeIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x - 7, y + 5, 4);
        dc.drawCircle(x + 7, y + 5, 4);
        dc.drawLine(x - 7, y + 5, x - 2, y - 4);
        dc.drawLine(x - 2, y - 4, x + 4, y - 4);
        dc.drawLine(x + 4, y - 4, x + 7, y + 5);
        dc.drawLine(x - 2, y - 4, x + 1, y + 5);
        dc.drawLine(x + 1, y + 5, x - 7, y + 5);
        dc.drawLine(x + 4, y - 4, x + 7, y - 8);
        dc.drawLine(x + 5, y - 8, x + 10, y - 8);
    }

    // Three rising bars with an arrow: training status.
    function drawTrainingStatusIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y + 10, x - 10, y + 2);
        dc.drawLine(x - 4, y + 10, x - 4, y - 2);
        dc.drawLine(x + 2, y + 10, x + 2, y - 7);
        dc.drawLine(x - 2, y + 1, x + 8, y - 9);
        dc.drawLine(x + 8, y - 9, x + 3, y - 9);
        dc.drawLine(x + 8, y - 9, x + 8, y - 4);
    }

    // Cloud cover: partly cloudy. A solid sun above right and a solid cloud below left, which
    // reads as "how much of the sky is covered". Filled shapes and the gap between them keep
    // both readable at icon size, and the solid cloud stays distinct from the open cloud the
    // precipitation slots use.
    function drawCloudIcon(dc, x, y, color) {
        dc.setColor(color, color);
        dc.fillCircle(x + 6, y - 5, 3.5);
        dc.fillCircle(x - 5, y + 3, 4);
        dc.fillCircle(x - 1, y + 2, 4.5);
        dc.fillRectangle(x - 9, y + 4, 11, 3);
        dc.fillCircle(x - 8, y + 5, 1.5);
        dc.fillCircle(x + 1, y + 5, 1.5);
    }

    // Sun with rays: UV index, distinct from the sunrise/sunset arcs.
    function drawSunRaysIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 5);
        dc.drawLine(x, y - 12, x, y - 7);
        dc.drawLine(x, y + 7, x, y + 12);
        dc.drawLine(x - 12, y, x - 7, y);
        dc.drawLine(x + 7, y, x + 12, y);
        dc.drawLine(x - 9, y - 9, x - 5, y - 5);
        dc.drawLine(x + 5, y - 5, x + 9, y - 9);
        dc.drawLine(x - 9, y + 9, x - 5, y + 5);
        dc.drawLine(x + 5, y + 5, x + 9, y + 9);
    }

    // Race distance badge: the km figure inside a rounded plate (52=5K, 53=10K, 54=21K, 55=42K).
    function drawRaceBadgeIcon(dc, x, y, color, kind) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 11, y - 9, 22, 18, 4);
        dc.setColor(color, color);
        var label = kind == 52 ? "5" : (kind == 53 ? "10" : (kind == 54 ? "21" : "42"));
        dc.drawText(x, y + 1, Graphics.FONT_XTINY, label,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Thermometer with a downward arrow: tomorrow's low, next to today's min/max.
    function drawTomorrowLowIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 9, y - 10, 6, 14, 3);
        dc.setColor(color, color);
        dc.fillCircle(x - 6, y + 7, 4.5);
        dc.fillRectangle(x - 7, y - 5, 2, 10);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x + 4, y - 8, x + 4, y + 6);
        dc.drawLine(x + 4, y + 6, x + 1, y + 3);
        dc.drawLine(x + 4, y + 6, x + 7, y + 3);
    }

    // Lightning bolt: thunderstorms.
    function drawLightningIcon(dc, x, y, color) {
        dc.setColor(color, color);
        dc.fillPolygon([[x + 5, y - 11], [x - 4, y + 1], [x + 1, y + 1], [x - 3, y + 11],
                        [x + 6, y - 2], [x + 1, y - 2]]);
    }

    // Spiral: tornado, hurricane, tropical storm, squall.
    function drawCycloneIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y - 2, 6, Graphics.ARC_CLOCKWISE, 200, 20);
        dc.drawArc(x, y - 9, 4, Graphics.ARC_COUNTER_CLOCKWISE, 200, 20);
        dc.drawLine(x - 1, y + 2, x - 1, y + 10);
        dc.setColor(color, color);
        dc.fillCircle(x - 1, y + 8, 1.6);
        dc.fillCircle(x - 1, y + 4, 2.2);
    }

    // Ice cube: icy surfaces.
    function drawIceIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 8, y - 8, 16, 16, 3);
        dc.drawLine(x - 8, y - 2, x + 8, y - 2);
        dc.drawLine(x - 2, y - 8, x - 2, y + 8);
        dc.drawLine(x + 3, y + 1, x + 3, y + 6);
        dc.setColor(color, color);
        dc.fillCircle(x - 5, y + 4, 1.4);
    }

    // Three stacked streaks: fog and mist.
    function drawFogIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 10, y - 6, x + 8, y - 6);
        dc.drawLine(x - 8, y, x + 10, y);
        dc.drawLine(x - 10, y + 6, x + 6, y + 6);
    }

    // Wavy bands: haze, smoke, dust, ash.
    function drawHazeIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        for (var row = 0; row < 3; row += 1) {
            var yy = y - 6 + row * 6;
            var x0 = x - 10;
            for (var i = 0; i < 3; i += 1) {
                dc.drawLine(x0 + i * 6.5, yy, x0 + i * 6.5 + 3, yy - 2);
                dc.drawLine(x0 + i * 6.5 + 3, yy - 2, x0 + i * 6.5 + 6.5, yy);
            }
        }
    }

    // Question mark: the watch reports no usable condition.
    function drawUnknownIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y - 4, 5, Graphics.ARC_CLOCKWISE, 160, 20);
        dc.drawLine(x + 1, y + 1, x + 1, y + 4);
        dc.setColor(color, color);
        dc.fillCircle(x + 1, y + 9, 2);
    }

    // Two short strokes: drizzle, lighter than rain.
    function drawDrizzleIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 4, y - 3, x - 5, y + 3);
        dc.drawLine(x + 1, y - 3, x, y + 3);
        dc.drawLine(x + 6, y - 3, x + 5, y + 3);
    }

    // Umbrella: reads as "chance of rain" next to the percentage, unlike the plain cloud the
    // slot used to share with the "no precipitation" state.
    function drawUmbrellaIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y - 2, 9, Graphics.ARC_CLOCKWISE, 180, 360);
        dc.drawLine(x - 9, y - 2, x + 9, y - 2);
        dc.drawLine(x, y - 2, x, y + 7);
        dc.drawLine(x, y + 7, x - 3, y + 7);
        dc.drawLine(x - 3, y + 7, x - 3, y + 4);
    }

    // Skier on a ski with a pole, for the skiing distance slot.
    function drawSkiIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        // Ski under the feet, tip turned up at the leading end.
        dc.drawLine(x - 9, y + 8, x + 6, y + 8);
        dc.drawLine(x + 6, y + 8, x + 10, y + 5);
        // Body leaning forward, pole trailing behind.
        drawThickLine(dc, x + 1, y + 7, x - 2, y - 2, 2);
        dc.drawLine(x - 6, y + 7, x - 9, y - 2);
        dc.setColor(color, color);
        dc.fillCircle(x - 3, y - 5, 2.5);
    }

    // Swimmer with a forward arm above the water, for the swimming distance slot.
    function drawSwimIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        drawThickLine(dc, x - 8, y - 6, x + 1, y - 3, 2);
        dc.setColor(color, color);
        dc.fillCircle(x + 6, y - 6, 3);
        drawWaveIcon(dc, x - 9, y + 4, color);
        drawWaveIcon(dc, x - 9, y + 9, color);
    }

    // A single wave crest: four short strokes rising and falling.
    function drawWaveIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var step = 4.5;
        for (var i = 0; i < 4; i += 1) {
            var x0 = x + i * step;
            dc.drawLine(x0, y, x0 + step / 2, y - 2);
            dc.drawLine(x0 + step / 2, y - 2, x0 + step, y);
        }
    }

    function drawPrecipIcon(dc, x, y, kind, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        // cloud: top arc + flat base
        dc.drawArc(x, y - 3, 7, Graphics.ARC_CLOCKWISE, 180, 360);
        dc.drawLine(x - 7, y + 4, x + 7, y + 4);
        if (kind == 8) { // rain: drops
            dc.drawLine(x - 4, y + 7, x - 5, y + 11);
            dc.drawLine(x, y + 7, x - 1, y + 11);
            dc.drawLine(x + 4, y + 7, x + 3, y + 11);
        } else if (kind == 9) { // snow: flakes
            dc.fillCircle(x - 4, y + 8, 1.2);
            dc.fillCircle(x, y + 10, 1.2);
            dc.fillCircle(x + 4, y + 8, 1.2);
        } else if (kind == 10) { // sleet: drop + flake
            dc.drawLine(x - 4, y + 7, x - 5, y + 11);
            dc.fillCircle(x, y + 9, 1.2);
            dc.drawLine(x + 4, y + 7, x + 3, y + 11);
        } else if (kind == 11) { // hail: pellets
            dc.fillCircle(x - 4, y + 9, 1.6);
            dc.fillCircle(x, y + 7, 1.6);
            dc.fillCircle(x + 4, y + 9, 1.6);
        } else if (kind == 14) { // plain cloud, no precipitation ("None"/"--")
        } else { // freezing rain
            dc.drawLine(x - 4, y + 7, x - 5, y + 11);
            dc.fillCircle(x + 4, y + 9, 1.4);
        }
    }

    function drawPanel(dc, x, y, width, height, fill) {
        dc.setColor(fill, fill);
        dc.fillRoundedRectangle(x, y, width, height, 10);
        dc.setColor(0x3E4952, 0x3E4952);
        dc.drawRoundedRectangle(x, y, width, height, 10);
    }

    function drawText(dc, x, y, text, font, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        var selectedFont = font == null ? Graphics.FONT_SMALL : font;
        dc.drawText(x, y, selectedFont, text, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawThickLine(dc, x1, y1, x2, y2, thickness) {
        var dx = x2 - x1;
        var dy = y2 - y1;
        var length = Math.sqrt(dx * dx + dy * dy);
        if (length <= 0) { return; }
        var ox = -dy / length;
        var oy = dx / length;
        for (var i = -thickness; i <= thickness; i += 1) {
            dc.drawLine(x1 + ox * i, y1 + oy * i, x2 + ox * i, y2 + oy * i);
        }
    }

    function drawCalendarIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x - 10, y - 9, 20, 19, 4);
        dc.drawLine(x - 9, y - 3, x + 9, y - 3);
        dc.drawLine(x - 4, y - 12, x - 4, y - 6);
        dc.drawLine(x + 4, y - 12, x + 4, y - 6);
    }

    function drawLocationIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y - 2, 7);
        dc.drawLine(x - 5, y + 2, x, y + 10);
        dc.drawLine(x + 5, y + 2, x, y + 10);
        dc.setColor(color, color);
        dc.fillCircle(x, y - 2, 3);
    }

    function drawThermometerIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 9, x, y + 4);
        dc.drawCircle(x, y + 7, 5);
        dc.setColor(color, color);
        dc.fillCircle(x, y + 7, 3);
    }

    function drawWindIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 9, y - 5, x + 7, y - 5);
        dc.drawLine(x - 11, y, x + 5, y);
        dc.drawLine(x - 6, y + 5, x + 9, y + 5);
        dc.drawCircle(x + 9, y - 5, 2);
    }

    function drawDropIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 10, x - 6, y + 2);
        dc.drawLine(x, y - 10, x + 6, y + 2);
        dc.drawArc(x, y + 2, 6, Graphics.ARC_CLOCKWISE, 0, 180);
    }


    function drawStepsIcon(dc, x, y, color) {
        dc.setColor(color, color);
        dc.fillCircle(x - 5, y - 5, 4);
        dc.fillCircle(x + 5, y + 4, 4);
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 9, y, x - 1, y + 5);
        dc.drawLine(x + 1, y + 9, x + 10, y + 1);
    }

    function drawHeartIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x - 5, y - 4, 6, Graphics.ARC_CLOCKWISE, 0, 180);
        dc.drawArc(x + 5, y - 4, 6, Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
        dc.drawLine(x - 10, y - 2, x, y + 10);
        dc.drawLine(x + 10, y - 2, x, y + 10);
    }

    function drawSunEventIcon(dc, x, y, sunrise, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(x, y + 5, 9, sunrise ? Graphics.ARC_CLOCKWISE : Graphics.ARC_COUNTER_CLOCKWISE, 0, 180);
        dc.drawLine(x - 12, y + 6, x + 12, y + 6);
        if (sunrise) {
            dc.drawLine(x, y - 11, x, y - 3);
            dc.drawLine(x - 9, y - 7, x - 5, y - 3);
            dc.drawLine(x + 9, y - 7, x + 5, y - 3);
        } else {
            dc.drawLine(x, y - 3, x, y - 11);
            dc.drawLine(x - 9, y - 3, x - 5, y - 7);
            dc.drawLine(x + 9, y - 3, x + 5, y - 7);
        }
    }

    function drawFlameIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x, y - 12, x - 9, y + 1);
        dc.drawLine(x - 9, y + 1, x - 8, y + 9);
        dc.drawLine(x - 8, y + 9, x, y + 12);
        dc.drawLine(x, y + 12, x + 9, y + 5);
        dc.drawLine(x + 9, y + 5, x + 5, y - 5);
        dc.drawLine(x + 5, y - 5, x, y - 12);
        dc.drawLine(x, y - 2, x - 4, y + 6);
        dc.drawLine(x - 4, y + 6, x + 3, y + 8);
    }

    function drawMountainIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawLine(x - 12, y + 9, x - 3, y - 8);
        dc.drawLine(x - 3, y - 8, x + 4, y + 2);
        dc.drawLine(x + 4, y + 2, x + 8, y - 7);
        dc.drawLine(x + 8, y - 7, x + 13, y + 9);
        dc.drawLine(x - 12, y + 9, x + 13, y + 9);
    }

    function drawBatteryIcon(dc, x, y, color) {
        // 16 px wide and 13 px tall, the size of the other field icons: the body was two
        // pixels narrower and two shorter on every side, which made it read as a speck next
        // to the percentage. The number carries the exact level, so the body only shows a
        // charge mark, now filling the whole inside instead of a small square.
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x - 8, y - 6, 14, 13);
        dc.drawRectangle(x + 6, y - 3, 2, 7);
        dc.setColor(color, color);
        dc.fillRectangle(x - 5, y - 3, 7, 7);
    }

    function drawIntensityIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(x, y, 10);
        dc.drawLine(x, y - 6, x, y);
        dc.drawLine(x, y, x + 5, y + 3);
    }

    // Body Battery: battery outline with a lightning bolt inside. Drawn in the same 16 x 13
    // box as the plain battery, but with the bolt filling the body, so the two read apart at
    // icon size: a charge mark for the watch's own level, a bolt for the energy metric.
    function drawBodyBatteryIcon(dc, x, y, color) {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawRectangle(x - 8, y - 6, 14, 13);
        dc.drawRectangle(x + 6, y - 3, 2, 7);
        dc.setColor(color, color);
        dc.fillPolygon([[x + 2, y - 6], [x - 6, y + 1], [x - 1, y + 1],
                        [x - 3, y + 6], [x + 5, y - 1], [x, y - 1]]);
    }

    // SpO2: droplet (folosește drawDropIcon existent mai jos).

    function drawWeatherIcon(dc, x, y, weather) {
        var condition = weather == null ? Weather.CONDITION_UNKNOWN : weather.condition;
        var night = isNightAt(weather);
        var sunny = condition == Weather.CONDITION_CLEAR || condition == Weather.CONDITION_MOSTLY_CLEAR || condition == Weather.CONDITION_FAIR;
        var partly = condition == Weather.CONDITION_PARTLY_CLOUDY || condition == Weather.CONDITION_PARTLY_CLEAR || condition == Weather.CONDITION_THIN_CLOUDS;
        var rainy = isRainCondition(condition);
        var snowy = isSnowCondition(condition);
        var storm = condition == Weather.CONDITION_THUNDERSTORMS || condition == Weather.CONDITION_SCATTERED_THUNDERSTORMS || condition == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS;
        var fog = condition == Weather.CONDITION_FOG || condition == Weather.CONDITION_MIST || condition == Weather.CONDITION_HAZE || condition == Weather.CONDITION_HAZY;
        var windy = condition == Weather.CONDITION_WINDY || condition == Weather.CONDITION_SQUALL;
        if ((sunny || partly) && !night) {
            dc.setColor(0xFFBD59, 0xFFBD59);
            dc.fillCircle(x + 1, y - 8, 11);
            dc.setColor(0xFFBD59, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x + 1, y - 25, x + 1, y - 21);
            dc.drawLine(x - 15, y - 8, x - 11, y - 8);
            dc.drawLine(x + 13, y - 8, x + 17, y - 8);
        }
        if (!sunny) {
            if (night) {
                dc.setColor(0xD6DDF5, 0xD6DDF5);
                dc.fillCircle(x + 16, y - 17, 7);
                dc.setColor(0x07090B, 0x07090B);
                dc.fillCircle(x + 20, y - 20, 6);
            }
            dc.setColor(0xDDE8EE, 0xDDE8EE);
            dc.fillCircle(x - 12, y + 2, 8);
            dc.fillCircle(x, y - 3, 12);
            dc.fillCircle(x + 12, y + 3, 8);
            dc.fillRectangle(x - 12, y + 2, 24, 9);
        }
        if (sunny && night) {
            dc.setColor(0xD6DDF5, 0xD6DDF5);
            dc.fillCircle(x, y - 8, 11);
            dc.setColor(0x07090B, 0x07090B);
            dc.fillCircle(x + 5, y - 12, 9);
        }
        if (rainy || storm) {
            dc.setColor(0x72C8EF, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - 8, y + 14, x - 10, y + 20);
            dc.drawLine(x, y + 14, x - 2, y + 20);
            dc.drawLine(x + 8, y + 14, x + 6, y + 20);
        } else if (snowy) {
            dc.setColor(0xBFE8FF, Graphics.COLOR_TRANSPARENT);
            drawSnowflake(dc, x - 7, y + 17);
            drawSnowflake(dc, x + 7, y + 17);
        }
        if (storm) {
            dc.setColor(0xFFBD59, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x + 3, y + 8, x - 2, y + 16);
            dc.drawLine(x - 2, y + 16, x + 3, y + 16);
            dc.drawLine(x + 3, y + 16, x - 1, y + 22);
        } else if (!snowy && fog) {
            dc.setColor(0xAFBBC5, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - 13, y + 14, x + 13, y + 14);
            dc.drawLine(x - 10, y + 19, x + 10, y + 19);
        } else if (!snowy && !fog && windy) {
            dc.setColor(0xA8DDEB, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - 15, y + 14, x + 12, y + 14);
            dc.drawLine(x - 10, y + 19, x + 8, y + 19);
        }
    }

    function isNightAt(weather) {
        var location = weather == null ? null : weather.observationLocationPosition;
        if (location == null) {
            location = mPositionCache;
        }
        if (location != null) {
            var now = Time.now();
            var sunrise = Weather.getSunrise(location, now);
            var sunset = Weather.getSunset(location, now);
            if (sunrise != null && sunset != null) {
                return now.lessThan(sunrise) || !now.lessThan(sunset);
            }
        }
        var hour = System.getClockTime().hour;
        return hour >= 19 || hour < 6;
    }

    function drawSnowflake(dc, x, y) {
        dc.drawLine(x - 3, y, x + 3, y);
        dc.drawLine(x, y - 3, x, y + 3);
        dc.drawLine(x - 2, y - 2, x + 2, y + 2);
        dc.drawLine(x - 2, y + 2, x + 2, y - 2);
    }

    function isRainCondition(condition) {
        return condition == Weather.CONDITION_RAIN || condition == Weather.CONDITION_LIGHT_RAIN || condition == Weather.CONDITION_HEAVY_RAIN || condition == Weather.CONDITION_DRIZZLE || condition == Weather.CONDITION_SCATTERED_SHOWERS || condition == Weather.CONDITION_LIGHT_SHOWERS || condition == Weather.CONDITION_SHOWERS || condition == Weather.CONDITION_HEAVY_SHOWERS || condition == Weather.CONDITION_CHANCE_OF_SHOWERS || condition == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN || condition == Weather.CONDITION_FREEZING_RAIN || condition == Weather.CONDITION_HAIL || condition == Weather.CONDITION_TORNADO || condition == Weather.CONDITION_HURRICANE || condition == Weather.CONDITION_TROPICAL_STORM;
    }

    function isSnowCondition(condition) {
        return condition == Weather.CONDITION_SNOW || condition == Weather.CONDITION_LIGHT_SNOW || condition == Weather.CONDITION_HEAVY_SNOW || condition == Weather.CONDITION_FLURRIES || condition == Weather.CONDITION_CHANCE_OF_SNOW || condition == Weather.CONDITION_CLOUDY_CHANCE_OF_SNOW || condition == Weather.CONDITION_WINTRY_MIX || condition == Weather.CONDITION_RAIN_SNOW || condition == Weather.CONDITION_LIGHT_RAIN_SNOW || condition == Weather.CONDITION_HEAVY_RAIN_SNOW || condition == Weather.CONDITION_CLOUDY_CHANCE_OF_RAIN_SNOW || condition == Weather.CONDITION_CHANCE_OF_RAIN_SNOW || condition == Weather.CONDITION_ICE_SNOW || condition == Weather.CONDITION_SLEET;
    }

    function value(input, fallback) {
        return input == null ? fallback : input.format("%d");
    }

    function grouped(input) {
        if (input == null) { return "--"; }
        var raw = input.format("%d");
        var out = "";
        var count = 0;
        for (var i = raw.length() - 1; i >= 0; i -= 1) {
            out = raw.substring(i, i + 1) + out;
            count += 1;
            if (count == 3 && i > 0) { out = "." + out; count = 0; }
        }
        return out;
    }

    function activeCalories(totalCalories) {
        // Garmin's ActivityMonitor exposes total daily calories, not active calories.
        // Estimate resting calories from the profile, prorated from midnight to now.
        if (totalCalories == null) { return null; }
        var profile = UserProfile.getProfile();
        if (profile == null || profile.birthYear == null || profile.height == null || profile.weight == null || profile.gender == null) {
            return null;
        }

        var now = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var age = now.year - profile.birthYear;
        if (age < 1 || profile.height <= 0 || profile.weight <= 0) { return null; }

        var weightKg = profile.weight / 1000.0;
        var restingCaloriesPerDay = 0.0;
        if (profile.gender == UserProfile.GENDER_MALE) {
            restingCaloriesPerDay = 5.2 - 6.116 * age + 7.628 * profile.height + 12.2 * weightKg;
        } else if (profile.gender == UserProfile.GENDER_FEMALE) {
            restingCaloriesPerDay = -197.6 - 6.116 * age + 7.628 * profile.height + 12.2 * weightKg;
        } else {
            return null;
        }

        var minutesToday = now.hour * 60 + now.min;
        var restingCaloriesSoFar = Math.round(minutesToday * restingCaloriesPerDay / 1440.0).toNumber();
        var active = (totalCalories - restingCaloriesSoFar).toNumber();
        return active < 0 ? 0 : active;
    }

    function weatherBackground(weather) {
        if (weather == null || weather.condition == null) { return 0x18232C; }
        var condition = weather.condition;
        if (condition == Weather.CONDITION_CLEAR || condition == Weather.CONDITION_MOSTLY_CLEAR || condition == Weather.CONDITION_FAIR) { return 0x392B16; }
        if (condition == Weather.CONDITION_PARTLY_CLOUDY || condition == Weather.CONDITION_PARTLY_CLEAR || condition == Weather.CONDITION_THIN_CLOUDS) { return 0x20313A; }
        if (isRainCondition(condition)) { return 0x10283A; }
        if (isSnowCondition(condition)) { return 0x273442; }
        if (condition == Weather.CONDITION_THUNDERSTORMS || condition == Weather.CONDITION_SCATTERED_THUNDERSTORMS || condition == Weather.CONDITION_CHANCE_OF_THUNDERSTORMS) { return 0x241B36; }
        if (condition == Weather.CONDITION_FOG || condition == Weather.CONDITION_MIST || condition == Weather.CONDITION_HAZE || condition == Weather.CONDITION_HAZY || condition == Weather.CONDITION_SMOKE) { return 0x303439; }
        if (condition == Weather.CONDITION_WINDY || condition == Weather.CONDITION_SQUALL) { return 0x1D3033; }
        if (condition == Weather.CONDITION_CLOUDY || condition == Weather.CONDITION_MOSTLY_CLOUDY) { return 0x2C3238; }
        return 0x18232C;
    }

    function nextSunEvent(weather) {
        var missing = {:sunrise => true, :time => "--:--"};
        if (weather == null || weather.observationLocationPosition == null) { return missing; }
        var location = weather.observationLocationPosition;
        var now = Time.now();
        var sunrise = Weather.getSunrise(location, now);
        var sunset = Weather.getSunset(location, now);
        if (sunrise != null && sunrise.greaterThan(now)) {
            return {:sunrise => true, :time => formatSunTime(location, sunrise)};
        }
        if (sunset != null && sunset.greaterThan(now)) {
            return {:sunrise => false, :time => formatSunTime(location, sunset)};
        }
        var tomorrow = now.add(new Time.Duration(Gregorian.SECONDS_PER_DAY));
        sunrise = Weather.getSunrise(location, tomorrow);
        if (sunrise != null) {
            return {:sunrise => true, :time => formatSunTime(location, sunrise)};
        }
        return missing;
    }

    // Turns Garmin's weather into the plain records WeatherClass.decide works on, so the
    // Percentage and hour of the rain-chance slot and the precipitation forecast all come
    // from one decision.
    // Garmin hands over the last observation its provider stored, not a live reading, so the
    // age decides how much the condition is allowed to say. An old one can still describe the
    // sky, but it cannot claim that precipitation is falling right now.
    function observationIsStale(weather) {
        if (weather == null || weather.observationTime == null) { return false; }
        var age = Time.now().value() - weather.observationTime.value();
        return age > WeatherClass.STALE_SECONDS;
    }

    function weatherDecision() {
        var weather = getWeatherSnapshot();
        var location = weather == null ? null : weather.observationLocationPosition;
        var current = null;
        if (weather != null) {
            current = {:c => weather.condition, :p => weather.precipitationChance,
                :stale => observationIsStale(weather)};
        }
        var now = Time.now();
        var hours = [];
        var list = hourlyForecast();
        if (list != null) {
            for (var i = 0; i < list.size(); i += 1) {
                var hour = list[i];
                if (hour == null) { continue; }
                var t = hour.forecastTime == null ? null : hour.forecastTime.value() - now.value();
                hours.add({:t => t, :c => hour.condition, :p => hour.precipitationChance,
                    :h => hourLabel(location, hour.forecastTime)});
            }
        }
        var days = [];
        var dayList = dailyForecast();
        if (dayList != null) {
            for (var d = 0; d < dayList.size(); d += 1) {
                var day = dayList[d];
                if (day == null) { continue; }
                var dt = day.forecastTime == null ? null : day.forecastTime.value() - now.value();
                days.add({:t => dt, :c => day.condition, :p => day.precipitationChance});
            }
        }
        return WeatherClass.decide(current, hours, days, PRECIP_WINDOW_HOURS);
    }

    function hourLabel(location, moment) {
        if (moment == null) { return null; }
        // OWM and the simulator hand over forecasts without an observation position; the
        // forecast moment is already in the wearer's local time, so it can be printed as is.
        var local = location == null ? moment : Gregorian.localMoment(location, moment);
        if (local == null) { local = moment; }
        var info = Gregorian.info(local, Time.FORMAT_SHORT);
        return info.hour.format("%02d") + ":" + info.min.format("%02d");
    }

    function formatSunTime(location, moment) {
        if (moment == null) { return "--:--"; }
        var local = Gregorian.localMoment(location, moment);
        if (local == null) { return "--:--"; }
        var info = Gregorian.info(local, Time.FORMAT_SHORT);
        return info.hour.format("%02d") + ":" + info.min.format("%02d");
    }

    function latestHeartRate() {
        // SensorHistory permission may not be granted yet on a real device;
        // the API throws in that case, and a watch face must never crash.
        try {
            var history = ActivityMonitor.getHeartRateHistory(3, true);
            if (history == null) { return null; }
            for (var i = 0; i < 3; i += 1) {
                var sample = history.next();
                if (sample == null) { return null; }
                if (sample.heartRate != null && sample.heartRate != ActivityMonitor.INVALID_HR_SAMPLE) {
                    return sample.heartRate;
                }
            }
        } catch (e) {
            return null;
        }
        return null;
    }

    function latestElevation() {
        try {
            var history = SensorHistory.getElevationHistory({:period => 2, :order => SensorHistory.ORDER_NEWEST_FIRST});
            var sample = history == null ? null : history.next();
            return sample == null ? null : sample.data;
        } catch (e) {
            return null;
        }
    }

    // ---------------------------------------------------------------------
    // Data Wall layout: 16 fields in seven rows around the time / analog dial.
    // Row 1 (2), row 2 (3), row 3 (3), center, row 4 (3), row 5 (2), row 6 (2),
    // row 7 (1) — the single field sits centred on the axis, the only shape the
    // round display still has room for at the very bottom.
    // ---------------------------------------------------------------------

    // One geometry for the whole wall: every cell is the same height, and every
    // row with the same field count uses the same columns, so the rules, the
    // dividers and the fields all land on the same grid.
    function wallGridLeft() { return 56; }
    function wallGridRight() { return 398; }
    function wallCellHeight() { return 40; }
    function wallRowCenters() { return [48, 88, 128, 308, 348, 388, 428]; }
    function wallRowFieldCounts() { return [2, 3, 3, 3, 2, 2, 1]; }

    // Cell centers inside the grid box: 342px / 3 = 114px cells, 342px / 2 = 171px cells.
    function wallColumnCenters(count, row) {
        // The top row is the closest to the round rim, and the outer columns there push
        // the icons and the value past the edge of the glass, so that row keeps its own,
        // narrower pair of columns near the middle.
        if (row == 0) { return [172, 282]; }
        if (count == 1) { return [227]; }
        if (count == 3) { return [113, 227, 341]; }
        return [142, 312];
    }

    // Text budget per row: it must stay inside its cell.
    function wallSlotWidths() { return [110, 108, 108, 108, 160, 160, 130]; }

    // Half-width of the glass still usable at height `y`: the display is round, so a row
    // near the top or the bottom has less room than the rectangular grid box suggests.
    function wallDiscHalfWidth(y, contentHalfHeight, margin) {
        var edge = y > 227 ? y - 227 : 227 - y;
        var dy = edge + contentHalfHeight;
        var r = 227 - margin;
        if (dy >= r) { return 0; }
        return Math.sqrt(r * r - dy * dy);
    }

    function slotPositions() {
        var rows = wallRowCenters();
        var counts = wallRowFieldCounts();
        var widths = wallSlotWidths();
        var positions = [];
        for (var r = 0; r < rows.size(); r += 1) {
            var xs = wallColumnCenters(counts[r], r);
            for (var c = 0; c < xs.size(); c += 1) {
                positions.add([xs[c], rows[r], widths[r]]);
            }
        }
        return positions;
    }

    function getTappedSlot(x, y) {
        var px = x / mScreenScale;
        var py = y / mScreenScale;
        var positions = slotPositions();
        for (var i = 0; i < positions.size(); i += 1) {
            var p = positions[i];
            var boxHeight = wallCellHeight();
            var left = p[0] - p[2] / 2;
            var top = p[1] - boxHeight / 2;
            if (px >= left && px <= left + p[2] && py >= top && py <= top + boxHeight) {
                return i + 1;
            }
        }
        return null;
    }

    function drawDataWallDigital(dc, clock, weather, lowPower) {
        dc.setColor(C_BG, C_BG);
        dc.clear();
        drawGridLines(dc, lowPower);
        var values = buildFieldValues();
        drawFieldGrid(dc, values, lowPower);
        drawDigitalCenter(dc, clock, lowPower);
        drawDateLine(dc, lowPower);
    }

    function drawDataWallAnalog(dc, clock, weather, lowPower) {
        dc.setColor(C_BG, C_BG);
        dc.clear();
        drawGridLines(dc, lowPower);
        // Full-screen hands go under the field grid so the fields stay readable.
        drawAnalogCenter(dc, clock, lowPower);
        var values = buildFieldValues();
        drawFieldGrid(dc, values, lowPower);
        drawDateLine(dc, lowPower);
    }

    // Hairline grid of the Data Wall layout: one horizontal rule per row
    // boundary and vertical rules between the fields of each row, all derived
    // from the same cell geometry the fields are placed with.
    function drawGridLines(dc, lowPower) {
        dc.setColor(lowPower ? C_LINE_DIM : C_LINE, Graphics.COLOR_TRANSPARENT);
        var rows = wallRowCenters();
        var counts = wallRowFieldCounts();
        var half = wallCellHeight() / 2;
        var left = wallGridLeft();
        var right = wallGridRight();
        // A rule closes every cell on its bottom edge — except the last row, whose rule
        // would fall on the rim — plus one opening the first lower row under the date.
        for (var r = 0; r < rows.size() - 1; r += 1) {
            dc.drawLine(left, rows[r] + half, right, rows[r] + half);
        }
        dc.drawLine(left, rows[3] - half, right, rows[3] - half);
        // Vertical rules sit midway between the field centers of the row, and span
        // exactly the cell height, so they never bleed into the neighbouring rows.
        for (var r = 0; r < rows.size(); r += 1) {
            var xs = wallColumnCenters(counts[r], r);
            for (var c = 1; c < xs.size(); c += 1) {
                var x = (xs[c - 1] + xs[c]) / 2;
                dc.drawLine(x, rows[r] - half, x, rows[r] + half);
            }
        }
    }

    function drawDigitalCenter(dc, clock, lowPower) {
        var use24 = System.getDeviceSettings().is24Hour;
        dc.setColor(lowPower ? C_DIM : C_TIME, Graphics.COLOR_TRANSPARENT);
        dc.drawText(185, 204, mWallTimeFont, formatClock(clock, use24),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (lowPower) { return; }
        dc.setColor(C_SECONDS, Graphics.COLOR_TRANSPARENT);
        dc.drawText(336, 204, mMetricFonts[1], clock.sec.format("%02d"),
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (!use24) {
            dc.setColor(C_ICON, Graphics.COLOR_TRANSPARENT);
            dc.drawText(336, 232, mMetricFonts[7], clock.hour < 12 ? "AM" : "PM",
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        // App version small on the right side, on the time's line.
        dc.setColor(0x8A9099, Graphics.COLOR_TRANSPARENT);
        dc.drawText(448, 204, mMetricFonts[7], APP_VERSION,
            Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Analog hands spanning the whole screen like VreDo's big clock: no dial
    // numerals, no tick marks, just thick hour/minute hands, a thin accent
    // second hand and an accent center dot. Drawn under the field grid.
    function drawAnalogCenter(dc, clock, lowPower) {
        var cx = 227;
        var cy = 222;
        var accent = lowPower ? C_DIM : C_AMBER_BRIGHT;
        var hourAngle = (((clock.hour % 12) + clock.min / 60.0) * 30 - 90) * Math.PI / 180.0;
        var minuteAngle = (clock.min * 6 - 90) * Math.PI / 180.0;
        var secondAngle = (clock.sec * 6 - 90) * Math.PI / 180.0;
        dc.setColor(lowPower ? C_DIM : C_TIME, Graphics.COLOR_TRANSPARENT);
        drawThickLine(dc, cx, cy, cx + Math.cos(hourAngle) * 120, cy + Math.sin(hourAngle) * 120, 6);
        drawThickLine(dc, cx, cy, cx + Math.cos(minuteAngle) * 185, cy + Math.sin(minuteAngle) * 185, 5);
        if (!lowPower) {
            dc.setColor(accent, Graphics.COLOR_TRANSPARENT);
            drawThickLine(dc, cx, cy, cx + Math.cos(secondAngle) * 212, cy + Math.sin(secondAngle) * 212, 2);
        }
        dc.setColor(accent, accent);
        dc.fillCircle(cx, cy, lowPower ? 3 : 5);
    }

    function drawDateLine(dc, lowPower) {
        var info = Gregorian.info(Time.now(), Time.FORMAT_MEDIUM);
        var text = info.day_of_week.substring(0, 3).toUpper() + " " +
                   info.day.format("%02d") + " " + info.month.toUpper();
        dc.setColor(lowPower ? C_DIM : C_AMBER, Graphics.COLOR_TRANSPARENT);
        dc.drawText(227, 274, mMetricFonts[1], text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function drawFieldGrid(dc, values, lowPower) {
        var positions = slotPositions();
        for (var i = 0; i < positions.size(); i += 1) {
            var idx = settingNumber("slot" + (i + 1).format("%d"), 0);
            if (idx <= 0) { continue; }
            var text = idx < values.size() ? values[idx] : "--";
            if (text == null || text.length() == 0) { text = "--"; }
            var p = positions[i];
            drawField(dc, p[0], p[1], p[2], idx, text, lowPower);
        }
    }

    // Small secondary line under the value, same as the complications slots:
    // VO2max gets "vo2max", the precipitation forecast gets its "when" ("in 5h", "now").
    function fieldSubtitle(idx) {
        if (idx == 17) { return "vo2max"; }
        if (idx == 26) { return rainAtLabel(); }
        if (idx == 27 && mPrecipWhen != null) { return mPrecipWhen; }
        return null;
    }

    // Precip forecast and rain chance: the "when" line sits on the right of the value.
    function fieldSubtitleOnRight(idx) {
        return idx == 26 || idx == 27;
    }

    // The precipitation forecast follows the condition (rain/snow/sleet/hail/freezing
    // rain), or the plain cloud when nothing is coming.
    function fieldIconDynamic(idx) {
        var icon = fieldIcon(idx);
        if (idx == 27 && mPrecipLabel != null) {
            var k = precipIconKind(mPrecipLabel);
            return k >= 0 ? k : 14;
        }
        // Rain chance shows the kind of precipitation the percentage is about, taken from the
        // same decision as the precipitation forecast.
        if (idx == 26) { return chanceIcon(icon); }
        return icon;
    }

    function drawField(dc, x, y, width, idx, text, lowPower) {
        var icon = fieldIconDynamic(idx);
        var iconWidth = icon == -1 ? 0 : 18;
        var gap = iconWidth > 0 ? 5 : 0;
        var subtitle = fieldSubtitle(idx);
        var onRight = fieldSubtitleOnRight(idx);
        var subGap = 4;
        // Tomorrow's low/high says so: a TMR in front of the pair, one font step larger
        // than the small text that follows a value.
        var prefix = idx == 52 ? "TMR" : null;
        var prefixFont = mMetricFonts[4];
        var prefixGap = prefix == null ? 0 : 4;
        var prefixWidth = prefix == null ? 0 : dc.getTextWidthInPixels(prefix, prefixFont) + prefixGap;
        // Training status text is long ("productive"); draw it with the smallest font.
        var font = idx == 46 ? mMetricFonts[7] : fitSlotFont(dc, text, width - iconWidth - gap - prefixWidth);
        var textWidth = dc.getTextWidthInPixels(text, font);
        var subWidth = subtitle == null ? 0 : dc.getTextWidthInPixels(subtitle, mMetricFonts[7]);
        var totalWidth = iconWidth + gap + prefixWidth + textWidth;
        if (subtitle != null) {
            if (onRight) { totalWidth += subGap + subWidth; }
            else if (subWidth > textWidth) { totalWidth = iconWidth + gap + subWidth; }
        }
        var left = x - totalWidth / 2;
        // The display is round: a group that would run past the rim is moved back
        // inside, so its value is never clipped by the edge of the glass.
        var halfGlass = wallDiscHalfWidth(y, 12, 2);
        var minLeft = 227 - halfGlass;
        var maxLeft = 227 + halfGlass - totalWidth;
        if (maxLeft < minLeft) { left = minLeft; }
        else if (left < minLeft) { left = minLeft; }
        else if (left > maxLeft) { left = maxLeft; }
        if (icon == -2) {
            drawLocationIcon(dc, left + iconWidth / 2, y, lowPower ? C_DIM_ICON : C_ICON);
        } else if (icon >= 0) {
            drawMetricIcon(dc, icon, left + iconWidth / 2, y,
                lowPower ? C_DIM_ICON : fieldIconColor(idx));
        }
        if (prefix != null) {
            dc.setColor(lowPower ? C_DIM : C_INK, Graphics.COLOR_TRANSPARENT);
            dc.drawText(left + iconWidth + gap, y, prefixFont, prefix,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        dc.setColor(lowPower ? C_DIM : C_INK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(left + iconWidth + gap + prefixWidth, y, font, text,
            Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        if (subtitle != null) {
            if (onRight) {
                dc.drawText(left + iconWidth + gap + textWidth + subGap, y, mMetricFonts[7], subtitle,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.drawText(left + iconWidth + gap, y + 14, mMetricFonts[7], subtitle,
                    Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }
    }

    function fitSlotFont(dc, text, maxWidth) {
        var candidates = [mMetricFonts[0], mMetricFonts[1], mMetricFonts[2], mMetricFonts[3],
                          mMetricFonts[4], mMetricFonts[5], mMetricFonts[6]];
        for (var i = 0; i < candidates.size(); i += 1) {
            if (dc.getTextWidthInPixels(text, candidates[i]) <= maxWidth) { return candidates[i]; }
        }
        return mMetricFonts[7];
    }

    // Icon per option, same order as settings.xml (50 options, grouped by
    // category) and same icon ids as VreDoWatchFace's metricIcons().
    function fieldIcon(idx) {
        var icons = [-1,
                     0, 33, 21, 22, 34, 23, 35, 5, 4, 20, 43, 7, 25,
                     1, 15, 36, -1, 26, 27, 44, 45,
                     17, 18, 29, 30, 41, 14, 19, 32, 16, 31, 50, 51, 2,
                     13, 37, 46, 38, 42, 24, -2,
                     52, 53, 54, 55, 49, 47, 48,
                     39, 40, 6,
                     63];
        if (idx < 0 || idx >= icons.size()) { return -1; }
        return icons[idx];
    }

    // Same accent palette as VreDoWatchFace's metricAccent(), keyed by icon id.
    function fieldIconColor(idx) {
        var icon = fieldIconDynamic(idx);
        if (icon == 0 || icon == 4) { return 0xFFB04B; }   // steps, active calories
        if (icon == 1) { return 0xFF6E73; }               // heart rate
        if (icon == 5) { return 0xA8DDEB; }               // elevation
        if (icon == 6) { return 0x70D9A0; }               // battery
        if (icon == 41) { return 0x6FB7E8; }              // rain chance umbrella
        if (icon == 9) { return 0xCFE8FF; }               // snow
        if (icon == 56 || icon == 57) { return 0xC7A2FF; } // storm, severe
        if (icon == 58) { return 0x9FD8FF; }              // ice
        if (icon == 59) { return 0xB9C4CC; }              // fog
        if (icon == 60) { return 0xC8B48A; }              // haze/smoke/dust/ash
        if (icon == 61) { return 0x8A9099; }              // unknown
        if (icon == 62) { return 0x6FB7E8; }              // drizzle
        if (icon == 63) { return 0x74C4F0; }              // tomorrow's low
        if (icon == 42) { return 0x8FB8FF; }              // UTC globe
        if (icon == 43 || icon == 44) { return 0xF0C45A; } // stopwatch, hourglass
        if (icon == 45) { return 0xA9A6FF; }              // sleep moon + star
        if (icon == 46) { return 0xE3B0FF; }              // next event calendar
        if (icon == 47) { return 0xFF9E6E; }              // weekly run
        if (icon == 48) { return 0x9BE07A; }              // weekly bike
        if (icon == 49) { return 0xD9C46A; }              // training status
        if (icon == 50) { return 0xAFC4D4; }              // cloud cover
        if (icon == 51) { return 0xFFCF5C; }              // UV index sun
        if (icon >= 52 && icon <= 55) { return 0xFF8F7A; } // race badges
        if (icon == 39) { return 0x9AD5F5; }              // ski distance
        if (icon == 40) { return 0x5FD3C8; }              // swim distance
        if (icon >= 8 && icon <= 12) { return 0x6FB7E8; } // weather detail icons
        return 0xD6B641;                                  // default amber
    }

    function formatClock(clock, use24) {
        if (use24) {
            return clock.hour.format("%02d") + ":" + clock.min.format("%02d");
        }
        var hour12 = clock.hour % 12;
        if (hour12 == 0) { hour12 = 12; }
        return hour12.format("%d") + ":" + clock.min.format("%02d");
    }

    function utcTimeText() {
        var info = Gregorian.utcInfo(Time.now(), Time.FORMAT_SHORT);
        return "UTC " + info.hour.format("%02d") + ":" + info.min.format("%02d");
    }

    // Local time prefixed with the UTC offset, e.g. "+2 12:14" or "-5 04:08".
    function localTimeText() {
        var now = Time.now();
        var local = Gregorian.info(now, Time.FORMAT_SHORT);
        var utc = Gregorian.utcInfo(now, Time.FORMAT_SHORT);
        var diff = (local.hour * 60 + local.min) - (utc.hour * 60 + utc.min);
        if (diff > 720) { diff -= 1440; } else if (diff < -720) { diff += 1440; }
        var sign = diff < 0 ? "-" : "+";
        var absMin = diff < 0 ? -diff : diff;
        var offText = sign + (absMin / 60).format("%d");
        if (absMin % 60 != 0) { offText += ":" + (absMin % 60).format("%02d"); }
        return offText + " " + local.hour.format("%02d") + ":" + local.min.format("%02d");
    }

    function formatEpochTime(raw) {
        if (raw == null) { return "--:--"; }
        var text = raw.toString();
        if (text.length() == 0) { return "--:--"; }
        var info = Gregorian.info(new Time.Moment(text.toNumber()), Time.FORMAT_SHORT);
        return info.hour.format("%02d") + ":" + info.min.format("%02d");
    }

    // Next sun event: sunrise before sunrise, sunset during the day, tomorrow's
    // sunrise after sunset. OWM cache wins when that source is selected.
    function sunEventText() {
        try {
            var now = Time.now();
            // Garmin's sunrise/sunset is always available, so resolve it first: with OWM
            // selected the synced times can be missing and the slot used to go blank.
            var weather = getWeatherSnapshot();
            var location = mPositionCache != null ? mPositionCache :
                           (weather == null ? null : weather.observationLocationPosition);
            var fallback = "--:--";
            if (location != null) {
                var sunrise = Weather.getSunrise(location, now);
                var sunset = Weather.getSunset(location, now);
                if (sunrise != null && sunrise.greaterThan(now)) {
                    fallback = formatSunTime(location, sunrise);
                } else if (sunset != null && sunset.greaterThan(now)) {
                    fallback = formatSunTime(location, sunset);
                } else {
                    var tomorrow = now.add(new Time.Duration(Gregorian.SECONDS_PER_DAY));
                    var sunriseTomorrow = Weather.getSunrise(location, tomorrow);
                    if (sunriseTomorrow != null) { fallback = formatSunTime(location, sunriseTomorrow); }
                }
            }
            if (useOwm()) {
                var sr = owmProp("owmSunrise");
                var ss = owmProp("owmSunset");
                var srM = sr != null && sr.length() > 0 ? new Time.Moment(sr.toNumber()) : null;
                var ssM = ss != null && ss.length() > 0 ? new Time.Moment(ss.toNumber()) : null;
                if (srM != null && srM.greaterThan(now)) { return formatEpochTime(sr); }
                if (ssM != null && ssM.greaterThan(now)) { return formatEpochTime(ss); }
            }
            return fallback;
        } catch (e) {
            return "--:--";
        }
    }


    // The complication-type constants are evaluated inside the try block: on
    // devices with an older CIQ version the symbol does not exist and referencing
    // it throws a Symbol Not Found error, which must not crash the watch face.
    function genericComplicationText(type) {
        try {
            var data = Complications.getComplication(new Complications.Id(type));
            if (data != null && data.value != null) { return data.value.toString(); }
        } catch (e) { }
        return "--";
    }

    function sleepScoreText() {
        try {
            return genericComplicationText(42 as Complications.Type) /* COMPIFICATION_TYPE_SLEEP_SCORE */;
        } catch (e) { }
        return "--";
    }

    function trainingStatusText() {
        try {
            return genericComplicationText(26 as Complications.Type) /* COMPIFICATION_TYPE_TRAINING_STATUS */.toLower();
        } catch (e) { }
        return "--";
    }

    function weeklyRunText() {
        try {
            var data = Complications.getComplication(new Complications.Id(19 as Complications.Type) /* WEEKLY_RUN_DISTANCE */);
            if (data != null && data.value != null) { return (data.value / 1000.0).format("%.1f") + "km"; }
        } catch (e) { }
        return "--";
    }

    function weeklyBikeText() {
        try {
            var data = Complications.getComplication(new Complications.Id(20 as Complications.Type) /* WEEKLY_BIKE_DISTANCE */);
            if (data != null && data.value != null) { return (data.value / 1000.0).format("%.1f") + "km"; }
        } catch (e) { }
        return "--";
    }

    // Race predictions come in seconds; show them in minutes.
    function racePredictorText(type) {
        try {
            var data = Complications.getComplication(new Complications.Id(type));
            if (data != null && data.value != null) { return raceTimeText(data.value); }
        } catch (e) { }
        return "--";
    }

    function race5kText() {
        try { return racePredictorText(27 as Complications.Type) /* RACE_PREDICTOR_5K */; } catch (e) { }
        return "--";
    }

    function race10kText() {
        try { return racePredictorText(28 as Complications.Type) /* RACE_PREDICTOR_10K */; } catch (e) { }
        return "--";
    }

    function raceHalfText() {
        try { return racePredictorText(29 as Complications.Type) /* RACE_PREDICTOR_HALF_MARATHON */; } catch (e) { }
        return "--";
    }

    function raceMarathonText() {
        try { return racePredictorText(30 as Complications.Type) /* RACE_PREDICTOR_MARATHON */; } catch (e) { }
        return "--";
    }


    // Min/max forecast for tomorrow (second daily entry, today's is the first).
    // A pair of temperatures as one string. Two equal numbers are impossible for a real day,
    // so they would read as broken data: a single temperature says the same thing without
    // looking like a bug.
    function lowHighText(low, high) {
        if (low == null && high == null) { return "--°"; }
        if (low == null) { return value(high, "--") + "°"; }
        if (high == null) { return value(low, "--") + "°"; }
        var lowText = value(low, "--");
        if (lowText.equals(value(high, "--"))) { return lowText + "°"; }
        return lowText + "/" + value(high, "--") + "°";
    }

    // Tomorrow's low and high as [low, high]. The daily entry is matched by the calendar day
    // it covers, not by its place in the list, and when it carries no usable pair the hourly
    // forecast of that same day answers instead.
    function tomorrowLowHigh() {
        var tomorrow = Time.now().add(new Time.Duration(Gregorian.SECONDS_PER_DAY));
        var wanted = Gregorian.info(tomorrow, Time.FORMAT_MEDIUM);
        var low = null;
        var high = null;
        var found = false;
        var days = dailyForecast();
        if (days != null) {
            for (var i = 0; i < days.size(); i += 1) {
                var day = days[i];
                if (day == null || day.forecastTime == null) { continue; }
                var when = Gregorian.info(day.forecastTime, Time.FORMAT_MEDIUM);
                if (when.day != wanted.day || when.month != wanted.month) { continue; }
                low = day.lowTemperature;
                high = day.highTemperature;
                found = true;
                break;
            }
            if (!found && days.size() > 1 && days[1] != null) {
                low = days[1].lowTemperature;
                high = days[1].highTemperature;
            }
        }
        var usable = low != null && high != null &&
            !value(low, "--").equals(value(high, "--"));
        if (!usable) {
            var hourLow = null;
            var hourHigh = null;
            var hours = hourlyForecast();
            if (hours != null) {
                for (var h = 0; h < hours.size(); h += 1) {
                    var hour = hours[h];
                    if (hour == null || hour.forecastTime == null || hour.temperature == null) { continue; }
                    var stamp = Gregorian.info(hour.forecastTime, Time.FORMAT_MEDIUM);
                    if (stamp.day != wanted.day || stamp.month != wanted.month) { continue; }
                    if (hourLow == null || hour.temperature < hourLow) { hourLow = hour.temperature; }
                    if (hourHigh == null || hour.temperature > hourHigh) { hourHigh = hour.temperature; }
                }
            }
            if (hourLow != null && hourHigh != null &&
                !value(hourLow, "--").equals(value(hourHigh, "--"))) {
                low = hourLow;
                high = hourHigh;
            } else if (low == null && high == null) {
                if (hourLow != null) { low = hourLow; }
                if (hourHigh != null) { high = hourHigh; }
            }
        }
        return [low, high];
    }

    function tomorrowLowHighText() {
        var pair = tomorrowLowHigh();
        return lowHighText(pair[0], pair[1]);
    }

    // All 53 selectable values, in the same order as MultiDataSettingsData.
    function buildFieldValues() {
        mWeatherDecision = weatherDecision();
        var precipInfo = precipForecastInfo();
        var sportTotals = sportDistanceTotals();
        mPrecipWhen = precipInfo[:when];
        mPrecipLabel = precipInfo[:label];
        mRainAt = rainAtText(mWeatherDecision);
        mRainLabel = mWeatherDecision[:kind];
        var monitor = ActivityMonitor.getInfo();
        var heartRate = latestHeartRate();
        var altitude = latestElevation();
        var stats = System.getSystemStats();
        var activeMinutes = monitor.activeMinutesWeek;
        var weeklyMinutes = (activeMinutes == null || activeMinutes.total == null)
            ? "--m" : activeMinutes.total.format("%d") + "m";
        var forecast = dailyForecast();
        var low = forecast != null && forecast.size() > 0 && forecast[0] != null
            ? forecast[0].lowTemperature : null;
        var high = forecast != null && forecast.size() > 0 && forecast[0] != null
            ? forecast[0].highTemperature : null;
        var current = getWeatherSnapshot();
        if (low == null && current != null) { low = current.lowTemperature; }
        if (high == null && current != null) { high = current.highTemperature; }
        // Low/High includes the current temperature too (like VreDo), so a cold
        // morning before the forecast updates still shows a correct minimum.
        if (current != null && current.temperature != null) {
            if (low == null || current.temperature < low) { low = current.temperature; }
            if (high == null || current.temperature > high) { high = current.temperature; }
        }

        var owmOn = useOwm();
        var owmTemp = owmOn ? owmProp("owmTemp") : null;
        var owmHum = owmOn ? owmProp("owmHumidity") : null;
        var owmWind = owmOn ? owmProp("owmWind") : null;
        var owmLow = owmOn ? owmProp("owmLow") : null;
        var owmHigh = owmOn ? owmProp("owmHigh") : null;
        var owmFeels = owmOn ? owmProp("owmFeels") : null;
        var owmPressure = owmOn ? owmProp("owmPressure") : null;
        var owmCloud = owmOn ? owmProp("owmCloud") : null;

        if (owmLow != null) { low = owmLow.toNumber(); }
        if (owmHigh != null) { high = owmHigh.toNumber(); }
        var wind = current == null ? null : current.windSpeed;
        if (owmWind != null) { wind = owmWind.toNumber() / 3.6; }
        var feels = owmFeels != null ? owmFeels.toNumber() :
                    (current == null ? null : current.feelsLikeTemperature);
        var pressure = current == null ? null : current.pressure;
        if (owmPressure != null) { pressure = owmPressure.toNumber(); }
        var cloud = owmCloud != null ? owmCloud.toNumber() :
                    (current == null ? null : current.cloudCover);

        var place = weatherLocation(current);
        if (place != null && place.length() > 14) { place = place.substring(0, 14); }

        // Same order as settings.xml / MultiDataSettingsData.options(), grouped
        // by category: activity, health, weather, time & date, location, training, device.
        return [
            "None",
            // Activity
            grouped(monitor.steps),
            value(monitor.stepGoal, "--"),
            distanceText(monitor.distance),
            value(monitor.floorsClimbed, "--"),
            value(monitor.floorsDescended, "--"),
            value(monitor.floorsClimbedGoal, "--"),
            value(monitor.metersClimbed, "--") + "m",
            altitude == null ? "--" : altitude.format("%d") + "m",
            grouped(activeCalories(monitor.calories)),
            value(monitor.calories, "--") + "kcal",
            (monitor.activeMinutesDay == null || monitor.activeMinutesDay.total == null)
                ? "--m" : monitor.activeMinutesDay.total.format("%d") + "m",
            weeklyMinutes,
            "--",
            // Health
            value(heartRate, "--") + "bpm",
            bodyBatteryText(),
            spo2Text(),
            vo2maxText(),
            value(monitor.respirationRate, "--") + "br",
            value(monitor.stressScore, "--"),
            recoveryText(monitor.timeToRecovery),
            sleepScoreText(),
            // Weather
            value(owmTemp != null ? owmTemp.toNumber() : (current == null ? null : current.temperature), "--") + "°",
            lowHighText(low, high),
            value(feels, "--") + "°",
            value(current == null ? null : current.dewPoint, "--") + "°",
            rainChanceText(),
            precipInfo[:label],
            wind == null ? "--km/h" : (wind * 3.6).format("%d") + "km/h",
            value(current == null ? null : current.windBearing, "--") + "°",
            value(owmHum != null ? owmHum.toNumber() : (current == null ? null : current.relativeHumidity), "--") + "%",
            pressureText(pressure),
            value(cloud, "--") + "%",
            value(current == null ? null : current.uvIndex, "--") + " UV",
            sunEventText(),
            // Time & date
            dayOfWeekText(),
            weekOfYearText(),
            nextEventText(),
            notificationCountText(),
            utcTimeText(),
            localTimeText(),
            // Location
            place == null ? "NO FIX" : place,
            // Training
            race5kText(),
            race10kText(),
            raceHalfText(),
            raceMarathonText(),
            trainingStatusText(),
            weeklyRunText(),
            weeklyBikeText(),
            sportDistanceText(sportTotals[:ski]),
            sportDistanceText(sportTotals[:swim]),
            // Device
            (stats.battery == null ? "--" : stats.battery.format("%d")) + "%",
            // Tomorrow's low/high comes from the second daily entry.
            tomorrowLowHighText()
        ];
    }
}

// Provides the 454px design coordinate space on smaller round displays.
class ScaledWatchFaceDc {
    var mTarget = null;
    var mScale = 1.0;
    var mSourceFonts = null;
    var mTargetFonts = null;

    function initialize(target, scale, sourceFonts, targetFonts) {
        mTarget = target;
        mScale = scale;
        mSourceFonts = sourceFonts;
        mTargetFonts = targetFonts;
    }

    function getWidth() { return 454; }
    function getHeight() { return 454; }
    function setColor(foreground, background) { mTarget.setColor(foreground, background); }
    function clear() { mTarget.clear(); }
    function drawCircle(x, y, radius) { mTarget.drawCircle(x * mScale, y * mScale, radius * mScale); }
    function fillCircle(x, y, radius) { mTarget.fillCircle(x * mScale, y * mScale, radius * mScale); }
    function drawLine(x1, y1, x2, y2) { mTarget.drawLine(x1 * mScale, y1 * mScale, x2 * mScale, y2 * mScale); }
    function drawArc(x, y, radius, arcType, startAngle, endAngle) {
        mTarget.drawArc(x * mScale, y * mScale, radius * mScale, arcType, startAngle, endAngle);
    }
    function drawRectangle(x, y, width, height) { mTarget.drawRectangle(x * mScale, y * mScale, width * mScale, height * mScale); }
    function fillRectangle(x, y, width, height) { mTarget.fillRectangle(x * mScale, y * mScale, width * mScale, height * mScale); }
    function drawRoundedRectangle(x, y, width, height, radius) {
        mTarget.drawRoundedRectangle(x * mScale, y * mScale, width * mScale, height * mScale, radius * mScale);
    }
    function fillRoundedRectangle(x, y, width, height, radius) {
        mTarget.fillRoundedRectangle(x * mScale, y * mScale, width * mScale, height * mScale, radius * mScale);
    }
    function fillPolygon(pts) {
        var scaled = new [pts.size()];
        for (var i = 0; i < pts.size(); i += 1) {
            scaled[i] = [pts[i][0] * mScale, pts[i][1] * mScale];
        }
        mTarget.fillPolygon(scaled);
    }
    function getTextWidthInPixels(text, font) {
        return mTarget.getTextWidthInPixels(text, scaledFont(font)) / mScale;
    }
    function drawText(x, y, font, text, justification) {
        mTarget.drawText(x * mScale, y * mScale, scaledFont(font), text, justification);
    }

    function scaledFont(font) {
        for (var i = 0; i < mSourceFonts.size(); i += 1) {
            if (font == mSourceFonts[i]) { return mTargetFonts[i]; }
        }
        return font;
    }
}

class VreDoComplicationBounds extends WatchUi.Drawable {
    function initialize(options) {
        Drawable.initialize(options);
    }

    function draw(dc) {
        if (!isVisible) { return; }
        var x = locX.toNumber();
        var y = locY.toNumber();
        var w = width.toNumber();
        var h = height.toNumber();
        dc.setColor(0xFFD34E, Graphics.COLOR_TRANSPARENT);
        dc.drawRoundedRectangle(x, y, w, h, 5);
        if (w > 4 && h > 4) {
            dc.drawRoundedRectangle(x + 2, y + 2, w - 4, h - 4, 3);
        }
    }
}


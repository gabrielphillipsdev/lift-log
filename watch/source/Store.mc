import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;
import Toybox.Time.Gregorian;

// Everything the watch keeps between launches: the last bootstrap from the server, the offline
// queue of things to upload, the in-progress session, and today's water total for the glance.
(:glance)
module Store {
    var idCounter = 0;

    function now() as Number {
        return Time.now().value();
    }

    function newId() as String {
        idCounter += 1;
        return now().format("%x") + "-" + idCounter.format("%x") + "-" + (Math.rand() % 65536).format("%04x");
    }

    function today() as String {
        var t = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return t.year.format("%04d") + "-" + t.month.format("%02d") + "-" + t.day.format("%02d");
    }

    function get(key as String) {
        return Application.Storage.getValue(key);
    }

    function put(key as String, value) as Void {
        Application.Storage.setValue(key, value);
    }

    // ---------------------------------------------------------------- bootstrap
    function boot() as Dictionary? {
        return get("boot") as Dictionary?;
    }

    function setting(key as String, dflt) {
        var b = boot();
        if (b == null) { return dflt; }
        var s = b["set"] as Dictionary;
        var v = s[key];
        return v == null ? dflt : v;
    }

    // ---------------------------------------------------------------- offline queue
    function enqueue(kind as String, rec as Dictionary) as Void {
        var q = get("queue") as Dictionary?;
        if (q == null) { q = {}; }
        var arr = q[kind] as Array?;
        if (arr == null) { arr = []; }
        // a record with the same id replaces the older copy (sessions get updated as they run)
        var id = rec["id"];
        var out = [];
        for (var i = 0; i < arr.size(); i++) {
            var r = arr[i] as Dictionary;
            if (r["id"] != id) { out.add(r); }
        }
        out.add(rec);
        q[kind] = out;
        put("queue", q);
    }

    function queueCount() as Number {
        var q = get("queue") as Dictionary?;
        if (q == null) { return 0; }
        var n = 0;
        var ks = q.keys();
        for (var i = 0; i < ks.size(); i++) { n += (q[ks[i]] as Array).size(); }
        return n;
    }

    // ---------------------------------------------------------------- water (also read by the glance)
    function water() as Number {
        var w = get("water") as Dictionary?;
        if (w == null || w["d"] != today()) { return 0; }
        return w["oz"] as Number;
    }

    function setWaterBase(oz) as Void {
        // server total for today, from the bootstrap
        put("water", {"d" => today(), "oz" => oz.toNumber()});
    }

    function addWater(oz as Number) as Void {
        put("water", {"d" => today(), "oz" => water() + oz});
        enqueue("water", {"id" => newId(), "ts" => now(), "oz" => oz});
    }
}

// Problems get queued like any other record and reach the server on the next sync,
// so a beta install can be troubleshot without plugging the watch in.
module Report {
    const VERSION = "0.5.0";

    function error(where as String, e) as Void {
        var msg = "";
        if (e instanceof Lang.Exception) {
            msg = (e as Lang.Exception).getErrorMessage();
            if (msg == null) { msg = "exception"; }
        } else if (e != null) {
            msg = e.toString();
        }
        Store.enqueue("errors", {"id" => Store.newId(), "ts" => Store.now(), "where" => where, "msg" => msg, "v" => VERSION});
    }
}

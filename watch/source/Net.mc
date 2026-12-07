import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.WatchUi;

// Upload the queue, then refresh the bootstrap. Web requests ride Bluetooth through the Garmin
// Connect app; when the phone is out of range they fail and everything simply stays queued.
module Net {
    var busy = false;
    var lastStatus = "not synced";
    var sending = null;   // the queue snapshot being uploaded

    function url(path as String) as String {
        return (Application.Properties.getValue("apiUrl") as String) + path;
    }

    function headers() as Dictionary {
        return {
            "Authorization" => "Bearer " + (Application.Properties.getValue("token") as String),
            "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON
        };
    }

    function sync() as Void {
        if (busy) { return; }
        busy = true;
        var q = Store.get("queue") as Dictionary?;
        if (q == null || Store.queueCount() == 0) {
            fetchBoot();
            return;
        }
        sending = q;
        Communications.makeWebRequest(url("/api/sync"), q,
            {:method => Communications.HTTP_REQUEST_METHOD_POST, :headers => headers(),
             :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON},
            new Method(Net, :onSynced));
    }

    function onSynced(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200) {
            // drop only what was sent; anything logged while uploading stays queued
            var q = Store.get("queue") as Dictionary?;
            if (q != null && sending != null) {
                var ks = sending.keys();
                for (var i = 0; i < ks.size(); i++) {
                    var sentIds = {};
                    var sent = sending[ks[i]] as Array;
                    for (var j = 0; j < sent.size(); j++) { sentIds[(sent[j] as Dictionary)["id"]] = true; }
                    var cur = q[ks[i]] as Array?;
                    if (cur == null) { continue; }
                    var keep = [];
                    for (var j = 0; j < cur.size(); j++) {
                        var r = cur[j] as Dictionary;
                        if (sentIds[r["id"]] == null) { keep.add(r); }
                    }
                    q[ks[i]] = keep;
                }
                Store.put("queue", q);
            }
            sending = null;
            fetchBoot();
        } else {
            sending = null;
            busy = false;
            lastStatus = code == 401 ? "bad token" : "offline · " + Store.queueCount() + " queued";
            WatchUi.requestUpdate();
        }
    }

    function fetchBoot() as Void {
        Communications.makeWebRequest(url("/api/watch/bootstrap"), null,
            {:method => Communications.HTTP_REQUEST_METHOD_GET, :headers => headers(),
             :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON},
            new Method(Net, :onBoot));
    }

    function onBoot(code as Number, data as Dictionary or String or Null) as Void {
        busy = false;
        if (code == 200 && data instanceof Dictionary) {
            Store.put("boot", data);
            // the server total already includes every upload that succeeded
            if (Store.queueCount() == 0) { Store.setWaterBase(data["wt"]); }
            lastStatus = "synced";
        } else {
            lastStatus = code == 401 ? "bad token" : "offline · " + Store.queueCount() + " queued";
        }
        WatchUi.requestUpdate();
    }
}

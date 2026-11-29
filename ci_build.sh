#!/bin/bash
set -e

if [ ! -f debug.keystore ]; then
  keytool -genkeypair -v -keystore debug.keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 36500 -dname "CN=Cricscore,OU=Mobile,O=ChanduPritam,L=Patna,ST=Bihar,C=IN" -startdate "2026/01/01 00:00:00"
fi

mkdir -p app/src/main/res/values
python3 -c '
import json
cid = "placeholder_client_id"
try:
    data = json.load(open("app/google-services.json"))
    for c in data.get("client", []):
        for o in c.get("oauth_client", []):
            if o.get("client_type") == 3 and o.get("client_id"):
                cid = o["client_id"]
                break
except Exception:
    pass
open("app/src/main/res/values/ci_strings.xml", "w").write(f"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources><string name=\"default_web_client_id\">{cid}</string></resources>\n")
'

grep -q "com.startapp:inapp-sdk" app/build.gradle.kts || sed -i 's/dependencies {/dependencies {\n    implementation("com.startapp:inapp-sdk:5.1.0")/' app/build.gradle.kts

python3 -c '
p = "app/src/main/AndroidManifest.xml"
s = open(p).read()
if "com.startapp.sdk.APPLICATION_ID" not in s:
    s = s.replace("</application>", "        <meta-data android:name=\"com.startapp.sdk.APPLICATION_ID\" android:value=\"210732074\" />\n    </application>", 1)
    open(p, "w").write(s)
'

python3 -c '
p = "app/src/main/java/com/example/data/repository/CricscoreRepository.kt"
s = open(p).read()
if "kotlinx.coroutines.flow.first" not in s:
    s = s.replace("import kotlinx.coroutines.flow.Flow", "import kotlinx.coroutines.flow.Flow\nimport kotlinx.coroutines.flow.first", 1)
if "hydrateMatchesFromCloud" not in s:
    restore_fn = """
    suspend fun hydrateMatchesFromCloud(docs: List<Map<String, Any>>) {
        if (docs.isEmpty()) return
        val existing = dao.observeAllMatches().first()
        for (d in docs) {
            val host = (d["hostTeam"] as? String)?.trim().orEmpty()
            val visitor = (d["visitorTeam"] as? String)?.trim().orEmpty()
            if (host.isEmpty() || visitor.isEmpty()) continue
            val summary = (d["summary"] as? String)?.trim().orEmpty()
            val already = existing.any {
                it.hostTeam.equals(host, ignoreCase = true) &&
                it.visitorTeam.equals(visitor, ignoreCase = true)
            }
            if (already) continue
            val overs = (d["totalOvers"] as? Number)?.toInt() ?: 10
            val players = (d["playersPerTeam"] as? Number)?.toInt() ?: 11
            val completed = (d["isCompleted"] as? Boolean) ?: false
            val tossW = (d["tossWinner"] as? String)?.ifBlank { host } ?: host
            val tossD = (d["tossDecision"] as? String)?.ifBlank { "BAT" } ?: "BAT"
            val newId = dao.insertMatch(
                MatchEntity(
                    hostTeam = host,
                    visitorTeam = visitor,
                    tossWinner = tossW,
                    tossDecision = tossD,
                    totalOvers = overs,
                    playersPerTeam = players,
                    wideReball = true,
                    wideRuns = 1,
                    noBallReball = true,
                    noBallRuns = 1,
                    lastManStands = false
                )
            )
            dao.updateMatchStatus(matchId = newId, isCompleted = completed, summary = summary)
            dao.insertEvent(
                BallEventEntity(
                    matchId = newId,
                    inningsNumber = 1,
                    sequence = 1,
                    eventType = EventType.START_INNINGS.name,
                    strikerName = "Batter 1",
                    nonStrikerName = "Batter 2",
                    bowlerName = "Bowler 1"
                )
            )
        }
    }
"""
    idx = s.rfind("}")
    if idx != -1:
        s = s[:idx] + restore_fn + "\n}\n"
        open(p, "w").write(s)
'

cat << 'EOF' > app/src/main/java/com/example/CloudMatchSyncer.kt
package com.example

import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import com.example.data.local.CricscoreDatabase
import com.example.data.local.PreferencesManager
import com.example.data.repository.CricscoreRepository
import com.google.firebase.Firebase
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.auth
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

@Composable
fun CloudMatchAutoRestorer() {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var syncedUid by remember { mutableStateOf<String?>(null) }

    DisposableEffect(Unit) {
        val listener = FirebaseAuth.AuthStateListener { auth ->
            val uid = auth.currentUser?.uid ?: return@AuthStateListener
            if (syncedUid == uid) return@AuthStateListener
            syncedUid = uid
            scope.launch {
                try {
                    val snap = Firebase.firestore.collection("live_matches")
                        .whereEqualTo("adminId", uid)
                        .get()
                        .await()
                    val list = snap.documents.mapNotNull { it.data }
                    if (list.isNotEmpty()) {
                        withContext(Dispatchers.IO) {
                            val db = CricscoreDatabase.getInstance(ctx.applicationContext)
                            val repo = CricscoreRepository(db.cricscoreDao(), PreferencesManager(ctx.applicationContext))
                            repo.hydrateMatchesFromCloud(list)
                        }
                    }
                } catch (_: Throwable) {}
            }
        }
        Firebase.auth.addAuthStateListener(listener)
        onDispose { Firebase.auth.removeAuthStateListener(listener) }
    }
}
EOF

python3 -c '
p = "app/src/main/java/com/example/MainActivity.kt"
s = open(p).read()
if "CloudMatchAutoRestorer" not in s:
    s = s.replace("val auth = Firebase.auth", "com.example.CloudMatchAutoRestorer()\n    val auth = Firebase.auth", 1)
    open(p, "w").write(s)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

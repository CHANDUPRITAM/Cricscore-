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
    for c in json.load(open("app/google-services.json")).get("client", []):
        for o in c.get("oauth_client", []):
            if o.get("client_type") == 3 and o.get("client_id"): cid = o["client_id"]
except Exception: pass
open("app/src/main/res/values/ci_strings.xml", "w").write(f"<resources><string name=\"default_web_client_id\">{cid}</string></resources>")
'

grep -q "com.startapp:inapp-sdk" app/build.gradle.kts || sed -i 's/dependencies {/dependencies {\n    implementation("com.startapp:inapp-sdk:5.1.0")/' app/build.gradle.kts
grep -q "com.startapp.sdk.APPLICATION_ID" app/src/main/AndroidManifest.xml || sed -i 's|</application>|        <meta-data android:name="com.startapp.sdk.APPLICATION_ID" android:value="210732074" />\n    </application>|' app/src/main/AndroidManifest.xml

mkdir -p app/src/main/java/com/example/ui/components
cat << 'EOF' > app/src/main/java/com/example/ui/components/CirclePhotoCropDialog.kt
package com.example.ui.components
import android.content.Context; import android.graphics.*; import android.net.Uri; import android.os.Build; import android.util.Base64
import androidx.compose.foundation.*; import androidx.compose.foundation.gestures.detectTransformGestures; import androidx.compose.foundation.layout.*; import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*; import androidx.compose.runtime.*; import androidx.compose.ui.*; import androidx.compose.ui.draw.clip; import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*; import androidx.compose.ui.graphics.drawscope.Stroke; import androidx.compose.ui.input.pointer.pointerInput; import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.*; import androidx.compose.ui.text.font.FontWeight; import androidx.compose.ui.unit.dp; import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.*; import java.io.ByteArrayOutputStream

@Composable
fun CirclePhotoCropDialog(imageUri: Uri, title: String = "Crop Photo", onDismiss: () -> Unit, onCropped: (String) -> Unit) {
    val ctx = LocalContext.current; val scope = rememberCoroutineScope()
    var bmp by remember(imageUri) { mutableStateOf<Bitmap?>(null) }
    var busy by remember { mutableStateOf(false) }
    var sc by remember { mutableFloatStateOf(1f) }
    var off by remember { mutableStateOf(Offset.Zero) }
    val boxPx = with(LocalDensity.current) { 240.dp.toPx() }
    LaunchedEffect(imageUri) {
        bmp = withContext(Dispatchers.IO) {
            try {
                if (Build.VERSION.SDK_INT >= 28) ImageDecoder.decodeBitmap(ImageDecoder.createSource(ctx.contentResolver, imageUri)) { d, i, _ ->
                    d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val m = maxOf(i.size.width, i.size.height); if (m > 720) d.setTargetSize((i.size.width * 720f / m).toInt(), (i.size.height * 720f / m).toInt())
                } else ctx.contentResolver.openInputStream(imageUri)?.use { BitmapFactory.decodeStream(it) }
            } catch (_: Throwable) { null }
        }
    }
    Dialog(onDismissRequest = { if (!busy) onDismiss() }) {
        Surface(shape = MaterialTheme.shapes.extraLarge) {
            Column(Modifier.padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(title, fontWeight = FontWeight.Bold); Spacer(Modifier.height(12.dp))
                Box(Modifier.size(240.dp).clip(CircleShape).background(Color.Black).pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        sc = (sc * zoom).coerceIn(1f, 4f); val mx = (boxPx * (sc - 1f)) / 2f
                        off = Offset((off.x + pan.x).coerceIn(-mx, mx), (off.y + pan.y).coerceIn(-mx, mx))
                    }
                }, contentAlignment = Alignment.Center) {
                    bmp?.let { Image(it.asImageBitmap(), null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize().graphicsLayer(sc, sc, translationX = off.x, translationY = off.y)) } ?: CircularProgressIndicator()
                    Canvas(Modifier.fillMaxSize()) { drawCircle(Color.White, style = Stroke(2.dp.toPx())) }
                }
                Slider(value = sc, onValueChange = { sc = it }, valueRange = 1f..4f)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = onDismiss) { Text("Cancel") }
                    Button(enabled = bmp != null && !busy, onClick = {
                        val b = bmp ?: return@Button; busy = true
                        scope.launch {
                            val res = withContext(Dispatchers.Default) {
                                try {
                                    val base = minOf(b.width, b.height).toFloat(); val side = (base / sc).toInt().coerceIn(1, minOf(b.width, b.height))
                                    val r = base / boxPx; val l = ((b.width / 2f) - (off.x * r) - side / 2f).toInt().coerceIn(0, (b.width - side).coerceAtLeast(0))
                                    val t = ((b.height / 2f) - (off.y * r) - side / 2f).toInt().coerceIn(0, (b.height - side).coerceAtLeast(0))
                                    val rz = Bitmap.createScaledBitmap(Bitmap.createBitmap(b, l, t, side, side), 128, 128, true)
                                    val out = ByteArrayOutputStream(); rz.compress(Bitmap.CompressFormat.JPEG, 70, out)
                                    "data:image/jpeg;base64," + Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
                                } catch (_: Throwable) { null }
                            }
                            busy = false; if (res != null) onCropped(res) else onDismiss()
                        }
                    }) { Text(if (busy) "Saving..." else "Crop & Save") }
                }
            }
        }
    }
}
EOF

python3 -c '
p = "app/src/main/java/com/example/data/repository/CricscoreRepository.kt"
s = open(p).read()
if "flow.first" not in s: s = s.replace("import kotlinx.coroutines.flow.Flow", "import kotlinx.coroutines.flow.Flow\nimport kotlinx.coroutines.flow.first", 1)
if "hydrateMatchesFromCloud" not in s:
    fn = """
    suspend fun hydrateMatchesFromCloud(docs: List<Map<String, Any>>) {
        val ex = dao.observeAllMatches().first()
        for (d in docs) {
            val h = (d["hostTeam"] as? String)?.trim().orEmpty(); val v = (d["visitorTeam"] as? String)?.trim().orEmpty()
            if (h.isEmpty() || v.isEmpty() || ex.any { it.hostTeam.equals(h, true) && it.visitorTeam.equals(v, true) }) continue
            val sum = (d["resultSummary"] as? String) ?: (d["chaseSummary"] as? String) ?: ""
            val st = (d["matchStatus"] as? String)?.uppercase().orEmpty()
            val id = dao.insertMatch(MatchEntity(hostTeam = h, visitorTeam = v, tossWinner = (d["tossWinner"] as? String)?.ifBlank { h } ?: h, tossDecision = (d["tossDecision"] as? String)?.ifBlank { "BAT" } ?: "BAT", totalOvers = (d["totalOvers"] as? Number)?.toInt() ?: 10, playersPerTeam = (d["playersPerTeam"] as? Number)?.toInt() ?: 11, wideReball = true, wideRuns = 1, noBallReball = true, noBallRuns = 1, lastManStands = false))
            dao.updateMatchStatus(id, (d["isCompleted"] as? Boolean) ?: (st == "COMPLETED" || st == "FINISHED"), sum)
            dao.insertEvent(BallEventEntity(matchId = id, inningsNumber = 1, sequence = 1, eventType = EventType.START_INNINGS.name, strikerName = "Batter 1", nonStrikerName = "Batter 2", bowlerName = "Bowler 1"))
        }
    }
"""
    s = s[:s.rfind("}")] + fn + "\n}\n"
    open(p, "w").write(s)
'

cat << 'EOF' > app/src/main/java/com/example/CloudMatchSyncer.kt
package com.example
import androidx.compose.runtime.*; import androidx.compose.ui.platform.LocalContext
import com.example.data.local.*; import com.example.data.repository.CricscoreRepository
import com.google.firebase.Firebase; import com.google.firebase.auth.*; import com.google.firebase.firestore.firestore
import kotlinx.coroutines.*; import kotlinx.coroutines.tasks.await

@Composable
fun CloudMatchAutoRestorer() {
    val ctx = LocalContext.current; val scope = rememberCoroutineScope(); var done by remember { mutableStateOf<String?>(null) }
    DisposableEffect(Unit) {
        val l = FirebaseAuth.AuthStateListener { a ->
            val u = a.currentUser?.uid ?: return@AuthStateListener; if (done == u) return@AuthStateListener; done = u
            scope.launch {
                try {
                    val c = Firebase.firestore.collection("live_matches")
                    val all = (c.whereEqualTo("adminId", u).get().await().documents + c.whereEqualTo("adminId", "").get().await().documents).distinctBy { it.id }.mapNotNull { it.data }
                    if (all.isNotEmpty()) withContext(Dispatchers.IO) { val db = CricscoreDatabase.getInstance(ctx.applicationContext); CricscoreRepository(db.cricscoreDao(), PreferencesManager(ctx.applicationContext)).hydrateMatchesFromCloud(all) }
                } catch (_: Throwable) {}
            }
        }
        Firebase.auth.addAuthStateListener(l); onDispose { Firebase.auth.removeAuthStateListener(l) }
    }
}
EOF

python3 -c '
p = "app/src/main/java/com/example/MainActivity.kt"
s = open(p).read()
if "CloudMatchAutoRestorer" not in s: open(p, "w").write(s.replace("val auth = Firebase.auth", "com.example.CloudMatchAutoRestorer()\n    val auth = Firebase.auth", 1))
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts

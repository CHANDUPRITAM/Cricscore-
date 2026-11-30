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

# 1. Interactive Circle Photo Crop Dialog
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

# 2. Global Completed Matches & All Admin Players Helper
cat << 'EOF' > app/src/main/java/com/example/ui/screens/GlobalCloudExtras.kt
package com.example.ui.screens
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.google.firebase.Firebase
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.tasks.await

data class CloudCompletedMatchItem(
    val code: String, val host: String, val visitor: String,
    val summary: String, val admin: String, val inn1: String, val inn2: String
)

@Composable
fun CompletedCloudMatchesTab(onOpenMatch: (String) -> Unit) {
    var list by remember { mutableStateOf<List<CloudCompletedMatchItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var search by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        try {
            val snap = Firebase.firestore.collection("live_matches").limit(150).get().await()
            list = snap.documents.mapNotNull { d ->
                val st = (d.getString("matchStatus") ?: "").uppercase()
                val done = (d.getBoolean("isCompleted") == true) || st == "COMPLETED" || st == "FINISHED" || !(d.getString("resultSummary").isNullOrBlank())
                if (!done) return@mapNotNull null
                CloudCompletedMatchItem(
                    code = d.id,
                    host = d.getString("hostTeam") ?: "Team A",
                    visitor = d.getString("visitorTeam") ?: "Team B",
                    summary = d.getString("resultSummary")?.ifBlank { d.getString("chaseSummary") ?: "Match Completed" } ?: "Match Completed",
                    admin = d.getString("adminName")?.ifBlank { "Admin" } ?: "Admin",
                    inn1 = d.getString("innings1Summary") ?: "",
                    inn2 = d.getString("innings2Summary") ?: ""
                )
            }
        } catch (_: Throwable) {}
        loading = false
    }

    val filtered = remember(list, search) {
        if (search.isBlank()) list else list.filter {
            it.host.contains(search, true) || it.visitor.contains(search, true) || it.code.contains(search, true) || it.admin.contains(search, true)
        }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize().widthIn(max = 680.dp),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item {
            OutlinedTextField(
                value = search, onValueChange = { search = it },
                placeholder = { Text("Search completed match, team, code...") },
                singleLine = true, modifier = Modifier.fillMaxWidth()
            )
        }
        if (loading) {
            item { Box(Modifier.fillMaxWidth().padding(24.dp)) { CircularProgressIndicator() } }
        } else if (filtered.isEmpty()) {
            item { Text("No completed matches found yet.", style = MaterialTheme.typography.bodyMedium) }
        } else {
            items(filtered, key = { it.code }) { m ->
                Card(
                    modifier = Modifier.fillMaxWidth().clickable { onOpenMatch(m.code) },
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
                ) {

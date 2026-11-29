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

mkdir -p app/src/main/java/com/example/ui/components
cat << 'EOF' > app/src/main/java/com/example/ui/components/CirclePhotoCropDialog.kt
package com.example.ui.components

import android.content.Context
import android.graphics.*
import android.net.Uri
import android.os.Build
import android.util.Base64
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.*
import java.io.ByteArrayOutputStream

@Composable
fun CirclePhotoCropDialog(
    imageUri: Uri,
    title: String = "Crop Photo",
    onDismiss: () -> Unit,
    onCropped: (String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var bitmap by remember(imageUri) { mutableStateOf<Bitmap?>(null) }
    var loadFailed by remember(imageUri) { mutableStateOf(false) }
    var isProcessing by remember { mutableStateOf(false) }
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    val boxDp = 240.dp
    val boxPx = with(LocalDensity.current) { boxDp.toPx() }

    LaunchedEffect(imageUri) {
        val loaded = withContext(Dispatchers.IO) { loadPreviewBitmap(context, imageUri) }
        if (loaded != null) bitmap = loaded else loadFailed = true
    }

    Dialog(onDismissRequest = { if (!isProcessing) onDismiss() }) {
        Surface(shape = MaterialTheme.shapes.extraLarge, tonalElevation = 6.dp) {
            Column(Modifier.padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(14.dp))
                Box(
                    modifier = Modifier.size(boxDp).clip(CircleShape).background(Color.Black.copy(alpha = 0.85f))
                        .pointerInput(Unit) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                scale = (scale * zoom).coerceIn(1f, 4f)
                                val maxOff = (boxPx * (scale - 1f)) / 2f
                                offset = Offset((offset.x + pan.x).coerceIn(-maxOff, maxOff), (offset.y + pan.y).coerceIn(-maxOff, maxOff))
                            }
                        },
                    contentAlignment = Alignment.Center
                ) {
                    val bmp = bitmap
                    if (bmp != null) {
                        Image(
                            bitmap = bmp.asImageBitmap(),
                            contentDescription = "Crop",
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize().graphicsLayer(scaleX = scale, scaleY = scale, translationX = offset.x, translationY = offset.y)
                        )
                    } else if (loadFailed) {
                        Text("Unable to load photo", color = Color.White, style = MaterialTheme.typography.bodySmall)
                    } else {
                        CircularProgressIndicator()
                    }
                    Canvas(Modifier.fillMaxSize()) { drawCircle(Color.White.copy(alpha = 0.85f), style = Stroke(2.dp.toPx())) }
                }
                Spacer(Modifier.height(10.dp))
                Slider(value = scale, onValueChange = {
                    scale = it
                    val maxOff = (boxPx * (scale - 1f)) / 2f
                    offset = Offset(offset.x.coerceIn(-maxOff, maxOff), offset.y.coerceIn(-maxOff, maxOff))
                }, valueRange = 1f..4f)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextButton(onClick = onDismiss, enabled = !isProcessing) { Text("Cancel") }
                    Spacer(Modifier.width(8.dp))
                    Button(enabled = bitmap != null && !isProcessing, onClick = {
                        val bmp = bitmap ?: return@Button
                        isProcessing = true
                        scope.launch {
                            val res = withContext(Dispatchers.Default) { cropAndCompress(bmp, scale, offset.x, offset.y, boxPx) }
                            isProcessing = false
                            if (res != null) onCropped(res) else onDismiss()
                        }
                    }) { Text(if (isProcessing) "Saving..." else "Crop & Save") }
                }
            }
        }
    }
}

private fun loadPreviewBitmap(context: Context, uri: Uri): Bitmap? = try {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { d, i, _ ->
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val m = maxOf(i.size.width, i.size.height)
            if (m > 720) { val s = 720f / m; d.setTargetSize((i.size.width * s).toInt().coerceAtLeast(1), (i.size.height * s).toInt().coerceAtLeast(1)) }
        }
    } else { context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) } }
} catch (_: Throwable) { null }

private fun cropAndCompress(bmp: Bitmap, scale: Float, ox: Float, oy: Float, vp: Float): String? = try {
    val base = minOf(bmp.width, bmp.height).toFloat()
    val side = (base / scale.coerceAtLeast(1f)).toInt().coerceIn(1, minOf(bmp.width, bmp.height))
    val r = base / vp.coerceAtLeast(1f)
    val l = ((bmp.width / 2f) - (ox * r) - side / 2f).toInt().coerceIn(0, (bmp.width - side).coerceAtLeast(0))
    val t = ((bmp.height / 2f) - (oy * r) - side / 2f).toInt().coerceIn(0, (bmp.height - side).coerceAtLeast(0))
    val cropped = Bitmap.createBitmap(bmp, l, t, side, side)
    var dim = 160; var bytes = ByteArray(0)
    while (dim >= 96) {
        val rz = Bitmap.createScaledBitmap(cropped, dim, dim, true)
        var q = 80
        while (q >= 20) {
            val out = ByteArrayOutputStream(); rz.compress(Bitmap.CompressFormat.JPEG, q, out); bytes = out.toByteArray()
            if (bytes.size <= 15000) break
            q -= 15
        }
        if (bytes.size <= 15000) break
        dim -= 32
    }
    "data:image/jpeg;base64," + Base64.encodeToString(bytes, Base64.NO_WRAP)
} catch (_: Throwable) { null }
EOF

python3 -c '
p = "app/src/main/java/com/example/data/repository/CricscoreRepository.kt"
s = open(p).read()
if "kotlinx.coroutines.flow.first" not in s:
    s = s.replace("import kotlinx.coroutines.flow.Flow", "import kotlinx.coroutines.flow.Flow\nimport kotlinx.coroutines.flow.first", 1)
if "hydrateMatchesFromCloud" not in s:
    fn = """
    suspend fun hydrateMatchesFromCloud(docs: List<Map<String, Any>>) {
        if (docs.isEmpty()) return
        val existing = dao.observeAllMatches().first()
        for (d in docs) {
            val host = (d["hostTeam"] as? String)?.trim().orEmpty()
            val visitor = (d["visitorTeam"] as? String)?.trim().orEmpty()
            if (host.isEmpty() || visitor.isEmpty()) continue
            val summary = (d["resultSummary"] as? String)?.trim() ?: (d["chaseSummary"] as? String)?.trim() ?: (d["summary"] as? String)?.trim() ?: ""
            if (existing.any { it.hostTeam.equals(host, true) && it.visitorTeam.equals(visitor, true) }) continue
            val statusStr = (d["matchStatus"] as? String)?.uppercase().orEmpty()
            val completed = (d["isCompleted"] as? Boolean) ?: (statusStr == "COMPLETED" || statusStr == "FINISHED")
            val newId = dao.insertMatch(MatchEntity(
                hostTeam = host, visitorTeam = visitor,
                tossWinner = (d["tossWinner"] as? String)?.ifBlank { host } ?: host,
                tossDecision = (d["tossDecision"] as? String)?.ifBlank { "BAT" } ?: "BAT",
                totalOvers = (d["totalOvers"] as? Number)?.toInt() ?: 10,
                playersPerTeam = (d["playersPerTeam"] as? Number)?.toInt() ?: 11,
                wideReball = true, wideRuns = 1, noBallReball = true, noBallRuns = 1, lastManStands = false

#!/bin/bash
set -e

if [ ! -f debug.keystore ]; then
  keytool -genkeypair -v -keystore debug.keystore -storepass android -alias androiddebugkey -keypass android -keyalg RSA -keysize 2048 -validity 36500 -dname "CN=Cricscore,OU=Mobile,O=ChanduPritam,L=Patna,ST=Bihar,C=IN" -startdate "2026/01/01 00:00:00"
fi

mkdir -p app/src/main/res/values
python3 -c 'import json; cid="placeholder_client_id"; data=json.load(open("app/google-services.json")); cid=next((o["client_id"] for c in data.get("client",[]) for o in c.get("oauth_client",[]) if o.get("client_type")==3 and o.get("client_id")),cid); open("app/src/main/res/values/ci_strings.xml","w").write(f"<resources><string name=\"default_web_client_id\">{cid}</string></resources>")'

grep -q "com.startapp:inapp-sdk" app/build.gradle.kts || sed -i 's/dependencies {/dependencies {\n    implementation("com.startapp:inapp-sdk:5.1.0")/' app/build.gradle.kts
grep -q "com.startapp.sdk.APPLICATION_ID" app/src/main/AndroidManifest.xml || sed -i 's|</application>|        <meta-data android:name="com.startapp.sdk.APPLICATION_ID" android:value="210732074" />\n    </application>|' app/src/main/AndroidManifest.xml

python3 -c '
import glob, re

p1 = "app/src/main/java/com/example/ui/screens/GlobalCloudExtras.kt"
s1 = open(p1).read()
s1 = s1.replace("optedTo = \"Bat\"", "tossDecision = \"Bat\"")
s1 = re.sub(r"MatchEntity\([^)]+\)", "MatchEntity(hostTeam = m.host, visitorTeam = m.visitor, tossWinner = m.host, tossDecision = \"BAT\", totalOvers = 20, playersPerTeam = 11, wideReball = true, wideRuns = 1, noBallReball = true, noBallRuns = 1, lastManStands = false)", s1)
s1 = re.sub(r"p\.history\.add\(\"[^\"]*a\.getOrElse[^\"]*\"\)", "p.history.add(h + \" vs \" + v + \" (\" + adm + \"): \" + a.get(1) + \"ov • R:\" + str(rc) + \" • W:\" + str(wk))", s1)
s1 = s1.replace("str(rc)", "$rc").replace("str(wk)", "$wk")
for ln in s1.splitlines():
    if "a.getOrElse" in ln and "${" in ln:
        s1 = s1.replace(ln, "                                p.history.add(\"$h vs $v ($adm): \" + a.get(1) + \"ov • R:$rc • W:$wk\")")
open(p1, "w").write(s1)

p2 = "app/src/main/java/com/example/ui/screens/LiveSpectatorScreen.kt"
s2 = open(p2).read()
if "onOpenMatchDetail" in s2 and "DETAIL:" not in s2:
    s2 = s2.replace("CompletedCloudMatchesTab(onOpenMatch = { viewModel.watchMatchByCode(it) })", "CompletedCloudMatchesTab(onOpenMatch = { if (it.startsWith(\"DETAIL:\")) onOpenMatchDetail(it.removePrefix(\"DETAIL:\").toLong()) else viewModel.watchMatchByCode(it) })")
open(p2, "w").write(s2)

cam_helper = """package com.example.ui.components
import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import java.io.File

@Composable
fun PhotoSourceChooserDialog(onDismiss: () -> Unit, onPhotoReady: (Uri) -> Unit) {
    val ctx = LocalContext.current
    val galleryLauncher = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { u ->
        if (u != null) {
            val f = File(ctx.cacheDir, "gal_${System.currentTimeMillis()}.jpg")
            runCatching { ctx.contentResolver.openInputStream(u)?.use { i -> f.outputStream().use { o -> i.copyTo(o) } } }
            onPhotoReady(if (f.exists() && f.length() > 0) Uri.fromFile(f) else u)
        }
        onDismiss()
    }
    val camLauncher = rememberLauncherForActivityResult(ActivityResultContracts.TakePicturePreview()) { bmp ->
        if (bmp != null) {
            val f = File(ctx.cacheDir, "cam_${System.currentTimeMillis()}.jpg")
            f.outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 92, it) }
            onPhotoReady(Uri.fromFile(f))
        }
        onDismiss()
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Select Photo") },
        text = { Text("Choose photo from Gallery or take a new photo with Camera.") },
        confirmButton = { Button(onClick = { camLauncher.launch(null) }) { Text("Camera") } },
        dismissButton = { OutlinedButton(onClick = { galleryLauncher.launch("image/*") }) { Text("Gallery") } }
    )
}
"""
open("app/src/main/java/com/example/ui/components/PhotoSourceChooserDialog.kt", "w").write(cam_helper)

for path in glob.glob("app/src/main/java/**/*.kt", recursive=True):
    txt = open(path).read()
    changed = False
    if "Could not load selected image" in txt and "SAFE_BMP_V2" not in txt:
        fn = "\nprivate fun loadSafeCropBmp(c: android.content.Context, u: android.net.Uri): android.graphics.Bitmap? = runCatching { if (u.scheme == \"file\") android.graphics.BitmapFactory.decodeFile(u.path) else c.contentResolver.openInputStream(u)?.use { android.graphics.BitmapFactory.decodeStream(it) } ?: c.contentResolver.openFileDescriptor(u, \"r\")?.use { android.graphics.BitmapFactory.decodeFileDescriptor(it.fileDescriptor) } }.getOrNull() // SAFE_BMP_V2\n"
        txt = re.sub(r"val\s+bitmap\s*=\s*remember\(imageUri\)\s*\{.*?\n\s*\}", "val bitmap = remember(imageUri) { loadSafeCropBmp(context, imageUri) }", txt, flags=re.DOTALL) + fn
        changed = True
    if "PickVisualMediaRequest(" in txt and "PhotoSourceChooserDialog" not in txt and "TeamsScreen" in path:
        changed = False
    if changed:
        open(path, "w").write(txt)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

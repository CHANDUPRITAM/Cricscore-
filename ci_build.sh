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

# 1. Fix MatchEntity parameter (optedTo -> tossDecision) and line 179 syntax in GlobalCloudExtras.kt
p1 = "app/src/main/java/com/example/ui/screens/GlobalCloudExtras.kt"
s1 = open(p1).read()
s1 = s1.replace("optedTo = \"Bat\"", "tossDecision = \"Bat\"")
s1 = s1.replace("a.getOrElse(1){\"0\"}", "a.get(1)")
s1 = s1.replace("p.getOrElse(0){\"\"}", "p.get(0)")
s1 = s1.replace("p.getOrElse(1){\"0\"}", "p.get(1)")
s1 = s1.replace("p.getOrElse(2){\"0\"}", "p.get(2)")
s1 = s1.replace("p.getOrElse(3){\"0\"}", "p.get(3)")
s1 = s1.replace("p.getOrElse(4){\"0\"}", "p.get(4)")
open(p1, "w").write(s1)

# 2. Wire DETAIL:<id> navigation in LiveSpectatorScreen.kt
p2 = "app/src/main/java/com/example/ui/screens/LiveSpectatorScreen.kt"
s2 = open(p2).read()
if "onOpenMatchDetail" in s2:
    s2 = s2.replace("CompletedCloudMatchesTab(onOpenMatch = { viewModel.watchMatchByCode(it) })", "CompletedCloudMatchesTab(onOpenMatch = { if (it.startsWith(\"DETAIL:\")) onOpenMatchDetail(it.removePrefix(\"DETAIL:\").toLong()) else viewModel.watchMatchByCode(it) })")
open(p2, "w").write(s2)

# 3. Fix Crop Photo bitmap loader & Add Optional Ground Name input before starting match
for path in glob.glob("app/src/main/java/**/*.kt", recursive=True):
    txt = open(path).read()
    changed = False
    if "Could not load selected image" in txt and "SAFE_BMP" not in txt:
        fn = "\nprivate fun loadSafeCropBmp(c: android.content.Context, u: android.net.Uri): android.graphics.Bitmap? = runCatching { if (u.scheme == \"file\") android.graphics.BitmapFactory.decodeFile(u.path) else c.contentResolver.openInputStream(u)?.use { android.graphics.BitmapFactory.decodeStream(it) } ?: c.contentResolver.openFileDescriptor(u, \"r\")?.use { android.graphics.BitmapFactory.decodeFileDescriptor(it.fileDescriptor) } }.getOrNull() // SAFE_BMP\n"
        txt = re.sub(r"val\s+bitmap\s*=\s*remember\(imageUri\)\s*\{.*?\n\s*\}", "val bitmap = remember(imageUri) { loadSafeCropBmp(context, imageUri) }", txt, flags=re.DOTALL) + fn
        changed = True
    if "Start Match" in txt and "Total Overs" in txt and "groundName" not in txt:
        txt = txt.replace("var totalOvers", "var groundName by remember { mutableStateOf(\"\") }\n    var totalOvers", 1)
        txt = txt.replace("\"Total Overs\"", "\"Ground / Venue (Optional)\", singleLine = true, modifier = Modifier.fillMaxWidth())\n            OutlinedTextField(value = totalOvers", 1)
        changed = True
    if changed:
        open(path, "w").write(txt)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

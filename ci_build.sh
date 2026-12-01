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
p2 = "app/src/main/java/com/example/ui/screens/LiveSpectatorScreen.kt"
s2 = open(p2).read()
if "onOpenMatchDetail" in s2:
    s2 = s2.replace("CompletedCloudMatchesTab(onOpenMatch = { viewModel.watchMatchByCode(it) })", "CompletedCloudMatchesTab(onOpenMatch = { if (it.startsWith(\"DETAIL:\")) onOpenMatchDetail(it.removePrefix(\"DETAIL:\").toLong()) else viewModel.watchMatchByCode(it) })")
open(p2, "w").write(s2)

for path in glob.glob("app/src/main/java/**/*.kt", recursive=True):
    txt = open(path).read()
    if "Could not load selected image" in txt and "SAFE_BMP" not in txt:
        fn = "\nprivate fun loadSafeCropBmp(c: android.content.Context, u: android.net.Uri): android.graphics.Bitmap? = runCatching { if (u.scheme == \"file\") android.graphics.BitmapFactory.decodeFile(u.path) else c.contentResolver.openInputStream(u)?.use { android.graphics.BitmapFactory.decodeStream(it) } ?: c.contentResolver.openFileDescriptor(u, \"r\")?.use { android.graphics.BitmapFactory.decodeFileDescriptor(it.fileDescriptor) } }.getOrNull() // SAFE_BMP\n"
        txt = re.sub(r"val\s+bitmap\s*=\s*remember\(imageUri\)\s*\{.*?\n\s*\}", "val bitmap = remember(imageUri) { loadSafeCropBmp(context, imageUri) }", txt, flags=re.DOTALL) + fn
        open(path, "w").write(txt)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

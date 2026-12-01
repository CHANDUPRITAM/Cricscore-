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
import glob

# 1. Fix Image Cropper URI loading across Android 13/14+ Photo Picker
for path in glob.glob("app/src/main/java/**/*.kt", recursive=True):
    txt = open(path).read()
    if "Could not load selected image" in txt and "openInputStream" in txt:
        txt = txt.replace("context.contentResolver.openInputStream(imageUri)", "runCatching { context.contentResolver.openInputStream(imageUri) }.getOrNull() ?: runCatching { java.io.File(imageUri.path ?: \"\").inputStream() }.getOrNull()")
        open(path, "w").write(txt)
    if "ActivityResultContracts.PickVisualMedia" in txt and "crop_safe_" not in txt:
        txt = txt.replace("onResult = { uri ->", "onResult = { rawUri -> val uri = rawUri?.let { u -> runCatching { val f = java.io.File(context.cacheDir, \"crop_safe_${System.currentTimeMillis()}.jpg\"); context.contentResolver.openInputStream(u)?.use { inp -> f.outputStream().use { out -> inp.copyTo(out) } }; android.net.Uri.fromFile(f) }.getOrDefault(u) };")
        open(path, "w").write(txt)

# 2. Put AllAdminSavedPlayersBanner directly at the top of main Players tab LazyColumn
for path in glob.glob("app/src/main/java/com/example/ui/screens/*.kt"):
    txt = open(path).read()
    if "fun AllPlayersCareerTab" in txt and "AllAdminSavedPlayersBanner" not in txt:
        idx = txt.find("fun AllPlayersCareerTab")
        sub = txt[idx:]
        if "LazyColumn(" in sub:
            sub = sub.replace("items(", "item(key = \"all_cloud_players_top\") { AllAdminSavedPlayersBanner() }\n            items(", 1)
            open(path, "w").write(txt[:idx] + sub)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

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
p = "app/src/main/java/com/example/ui/screens/GlobalCloudExtras.kt"
s = open(p).read()
s = s.replace("val st = if (p.size >= 6) \"Bat: ${p.getOrElse(1){\"0\"}}(${p.getOrElse(2){\"0\"}}b) • 4s:${p.getOrElse(3){\"0\"}} 6s:${p.getOrElse(4){\"0\"}}\"", "val st = if (p.size >= 6) \"Bat: ${p[1]}(${p[2]}b) 4s:${p[3]} 6s:${p[4]}\"")
s = s.replace("val st = if (p.size >= 6) \"Bowl: ${p.getOrElse(1){\"0\"}}ov • R:${p.getOrElse(3){\"0\"}} • W:${p.getOrElse(4){\"0\"}}\"", "val st = if (p.size >= 6) \"Bowl: ${p[1]}ov R:${p[3]} W:${p[4]}\"")
# Fix missing closing brace or paren near line 194
lines = s.splitlines()
fixed = []
for ln in lines:
    if "val st = if (p.size >= 6)" in ln and ln.count("\"") % 2 != 0:
        ln = ln + "\""
    if "val st = if (p.size >= 6)" in ln and ln.count("(") > ln.count(")"):
        ln = ln + ")" * (ln.count("(") - ln.count(")"))
    fixed.append(ln)
s = "\n".join(fixed)
if s.count("{") > s.count("}"):
    s += "\n" + ("}\n" * (s.count("{") - s.count("}")))
open(p, "w").write(s)

p2 = "app/src/main/java/com/example/ui/screens/SpectatorPlayerCareerSheet.kt"
s2 = open(p2).read()
if "AllAdminSavedPlayersBanner" not in s2:
    s2 = s2.replace("items(filteredPlayers", "item(key = \"global_admin_players\") { AllAdminSavedPlayersBanner() }\n        items(filteredPlayers", 1)
    if "AllAdminSavedPlayersBanner" not in s2:
        s2 = s2.replace("items(", "item(key = \"global_admin_players\") { AllAdminSavedPlayersBanner() }\n        items(", 1)
    open(p2, "w").write(s2)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

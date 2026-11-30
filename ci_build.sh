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
p = "app/src/main/java/com/example/ui/screens/LiveSpectatorScreen.kt"
s = open(p).read()
if "CompletedCloudMatchesTab" not in s:
    s = s.replace("selectedTopTab == 1", "selectedTopTab == 2").replace("selectedTopTab = 1", "selectedTopTab = 2")
    s = s.replace("text = \"Players Career$countLabel\"", "text = \"Completed\", maxLines = 1, fontWeight = if (selectedTopTab == 1) FontWeight.Bold else FontWeight.Medium) }\n            Tab(selected = selectedTopTab == 2, onClick = { selectedTopTab = 2 }, text = { Text(text = \"Players Career$countLabel\"")
    s = s.replace("if (selectedTopTab == 0) {", "if (selectedTopTab == 1) { CompletedCloudMatchesTab(onOpenMatch = { viewModel.watchMatchByCode(it) }) } else if (selectedTopTab == 0) {")
    open(p, "w").write(s)
p2 = "app/src/main/java/com/example/ui/screens/SpectatorPlayerCareerSheet.kt"
s2 = open(p2).read()
if "AllAdminSavedPlayersBanner" not in s2 and "LazyColumn(" in s2:
    s2 = s2.replace("LazyColumn(", "LazyColumn(\n        content = {\n            item(key = \"all_admin_pl\") { AllAdminSavedPlayersBanner() }\n        }\n    )\n    if (false) LazyColumn(", 1)
    open(p2, "w").write(s2)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

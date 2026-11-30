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
import re
p = "app/src/main/java/com/example/ui/screens/LiveSpectatorScreen.kt"
s = open(p).read()
pattern = r"Tab\(\s*selected\s*=\s*selectedTopTab\s*==\s*1,.*?Box\("
replacement = """Tab(
                selected = selectedTopTab == 1,
                onClick = { selectedTopTab = 1 },
                text = { Text("Completed", maxLines = 1, fontWeight = if (selectedTopTab == 1) FontWeight.Bold else FontWeight.Medium) }
            )
            Tab(
                selected = selectedTopTab == 2,
                onClick = { selectedTopTab = 2 },
                text = {
                    val countLabel = if (allSearchablePlayers.isNotEmpty()) " (${allSearchablePlayers.size})" else ""
                    Text("Players Career$countLabel", maxLines = 1, fontWeight = if (selectedTopTab == 2) FontWeight.Bold else FontWeight.Medium)
                }
            )
        }

        Box("""
s = re.sub(pattern, replacement, s, count=1, flags=re.DOTALL)
s = s.replace("selectedTopTab == 1", "selectedTopTab == 2")
s = s.replace("onClick = { selectedTopTab = 1 }", "onClick = { selectedTopTab = 2 }")
s = s.replace("selected = selectedTopTab == 2,\n                onClick = { selectedTopTab = 2 },\n                text = { Text(\"Completed\"", "selected = selectedTopTab == 1,\n                onClick = { selectedTopTab = 1 },\n                text = { Text(\"Completed\"")
if "CompletedCloudMatchesTab" not in s:
    s = s.replace("if (selectedTopTab == 0) {", "if (selectedTopTab == 1) { CompletedCloudMatchesTab(onOpenMatch = { viewModel.watchMatchByCode(it); selectedTopTab = 0 }) } else if (selectedTopTab == 0) {", 1)
else:
    s = s.replace("viewModel.watchMatchByCode(it)", "viewModel.watchMatchByCode(it); selectedTopTab = 0")
open(p, "w").write(s)

p2 = "app/src/main/java/com/example/ui/screens/SpectatorPlayerCareerSheet.kt"
s2 = open(p2).read()
if "AllAdminSavedPlayersBanner" not in s2:
    s2 = s2.replace("items(", "item(key = \"global_admin_players\") { AllAdminSavedPlayersBanner() }\n        items(", 1)
    open(p2, "w").write(s2)
'

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

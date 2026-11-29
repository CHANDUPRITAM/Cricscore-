#!/bin/bash
set -e

# 1. Fixed Permanent Keystore (Same signature for all future updates!)
if [ ! -f cricscore_perm.jks ]; then
  keytool -genkeypair -v -keystore cricscore_perm.jks -storepass "CricscorePermanent2026" -alias "cricscore_main" -keypass "CricscorePermanent2026" -keyalg RSA -keysize 2048 -validity 36500 -dname "CN=Cricscore,OU=Mobile,O=ChanduPritam,L=Patna,ST=Bihar,C=IN" -startdate "2026/01/01 00:00:00"
fi

mkdir -p app/src/main/res/values
cat << 'EOF' > app/src/main/res/values/ci_strings.xml
<?xml version="1.0" encoding="utf-8"?>
<resources><string name="default_web_client_id">placeholder_client_id</string></resources>
EOF

# 2. Add Start.io SDK & Your App ID (210732074)
grep -q "com.startapp:inapp-sdk" app/build.gradle.kts || sed -i 's/dependencies {/dependencies {\n    implementation("com.startapp:inapp-sdk:5.1.0")/' app/build.gradle.kts

python3 -c '
p = "app/src/main/AndroidManifest.xml"
s = open(p).read()
if "com.startapp.sdk.APPLICATION_ID" not in s:
    s = s.replace("</application>", "        <meta-data android:name=\"com.startapp.sdk.APPLICATION_ID\" android:value=\"210732074\" />\n    </application>", 1)
    open(p, "w").write(s)
'

# 3. Configure Permanent Signing in app/build.gradle.kts so updates NEVER erase user data
python3 -c '
p = "app/build.gradle.kts"
s = open(p).read()
if "cricscore_perm.jks" not in s:
    s = s.replace("buildTypes {", """signingConfigs {
        getByName("debug") {
            storeFile = file("../cricscore_perm.jks")
            storePassword = "CricscorePermanent2026"
            keyAlias = "cricscore_main"
            keyPassword = "CricscorePermanent2026"
        }
    }
    buildTypes {""", 1)
    open(p, "w").write(s)
'

# 4. Cloud Auto-Restore Helper (Restores user matches from Firestore on Login)
cat << 'EOF' > app/src/main/java/com/example/CloudRestoreHelper.kt
package com.example

import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.firestore

object CloudRestoreHelper {
    private var syncedUid: String? = null

    fun restoreAdminMatchesIfNeeded(onMatchesFetched: (List<Map<String, Any>>) -> Unit = {}) {
        val uid = Firebase.auth.currentUser?.uid ?: return
        if (syncedUid == uid) return
        syncedUid = uid
        try {
            Firebase.firestore.collection("live_matches")
                .whereEqualTo("adminId", uid)
                .get()
                .addOnSuccessListener { snap ->
                    val list = snap.documents.mapNotNull { it.data }
                    onMatchesFetched(list)
                }
        } catch (_: Throwable) {}
    }
}
EOF

sed -i "s/versionName = \".*\"/versionName = \"v1.0.$RUN_NUM\"/" app/build.gradle.kts
sed -i "s/versionCode = [0-9]*/versionCode = $RUN_NUM/" app/build.gradle.kts
gradle assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk Cricscore.apk

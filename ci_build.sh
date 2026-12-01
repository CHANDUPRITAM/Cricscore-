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
import re, glob

p = "app/src/main/java/com/example/ui/screens/GlobalCloudExtras.kt"
s = open(p).read()
s = s.replace(".limit(150)", ".limit(500)")
s = s.replace("if (h.isEmpty() && v.isEmpty()) continue", "val rawAll = d.data?.values?.joinToString(\" \") ?: \"\"")
s = s.replace("it.admin.contains(search, true)", "it.admin.contains(search, true) || it.batLines.any { b -> b.contains(search, true) } || it.bowlLines.any { b -> b.contains(search, true) }")
head, sep, _ = s.partition("fun AllAdminSavedPlayersBanner()")
if sep:
    body = """fun AllAdminSavedPlayersBanner() {
    var players by remember { mutableStateOf<List<Triple<String, String, String>>>(emptyList()) }
    var q by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        try {
            val map = linkedMapOf<String, Triple<String, String, String>>()
            val db = targetDb()
            fun addP(raw: String?, team: String, info: String = "Saved Player") {
                val nm = raw?.substringBefore("|")?.substringBefore(":")?.substringBefore("(")?.replace("*", "")?.trim().orEmpty()
                if (nm.isBlank() || nm.equals("Batter", true) || nm.equals("Batter 2", true) || nm.equals("Bowler", true)) return
                val k = nm.lowercase()
                val old = map.get(k)
                if (old == null || (old.third == "Saved Player" && info != "Saved Player") || info.contains("W:5") || info.contains("W:4")) {
                    map.put(k, Triple(nm, team, info))
                }
            }
            for (d in db.collection("live_matches").limit(500).get().await().documents) {
                val h = d.getString("hostTeam") ?: "Team A"
                val v = d.getString("visitorTeam") ?: "Team B"
                val adm = d.getString("adminName")?.ifBlank { "Admin" } ?: "Admin"
                addP(d.getString("strikerName"), "$h ($adm)")
                addP(d.getString("nonStrikerName"), "$h ($adm)")
                addP(d.getString("bowlerName"), "$v ($adm)")
                (d.get("battingCardLines") as? List<*>)?.forEach { l ->
                    val a = (l as? String)?.split("|") ?: return@forEach
                    val st = if (a.size >= 6) "Bat: " + a.getOrElse(1){"0"} + "(" + a.getOrElse(2){"0"} + "b) 4s:" + a.getOrElse(3){"0"} + " 6s:" + a.getOrElse(4){"0"} else "Played in $h vs $v"
                    addP(a.firstOrNull(), "$h ($adm)", st)
                }
                (d.get("bowlingCardLines") as? List<*>)?.forEach { l ->
                    val a = (l as? String)?.split("|") ?: return@forEach
                    val st = if (a.size >= 6) "Bowl: " + a.getOrElse(1){"0"} + "ov R:" + a.getOrElse(3){"0"} + " W:" + a.getOrElse(4){"0"} else "Bowled in $h vs $v"
                    addP(a.firstOrNull(), "$v ($adm)", st)
                }
            }
            for (u in db.collection("users").limit(200).get().await().documents) {
                val un = u.getString("displayName") ?: u.getString("name") ?: u.getString("email")?.substringBefore("@") ?: "Admin"
                (u.get("savedTeams") as? List<*>)?.forEach { t ->
                    val tm = t as? Map<*, *> ?: return@forEach
                    val tn = (tm.get("name") as? String) ?: "Saved Team"
                    (tm.get("players") as? List<*>)?.forEach { pl ->
                        addP((pl as? Map<*, *>)?.get("name") as? String ?: (pl as? String), "$tn ($un)")
                    }
                }
            }
            players = map.values.toList()
        } catch (_: Throwable) {}
    }
    if (players.isNotEmpty()) {
        val shown = if (q.isBlank()) players else players.filter { it.first.contains(q, true) || it.second.contains(q, true) || it.third.contains(q, true) }
        Card(Modifier.fillMaxWidth().padding(12.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer)) {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("All App Players & Career (${players.size})", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                OutlinedTextField(value = q, onValueChange = { q = it }, placeholder = { Text("Search any player (e.g. Sachidanand)...") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                shown.take(120).forEach { (name, team, stats) ->
                    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(name, fontWeight = FontWeight.Bold)
                            Text(team, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
                        }
                        Text(stats, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    HorizontalDivider()
                }
            }
        }
    }
}
"""
    open(p, "w").write(head + body)

p2 = "app/src/main/java/com/example/ui/screens/LiveSpectatorScreen.kt"
s2 = open(p2).read()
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
                    Text("Players$countLabel", maxLines = 1, fontWeight = if (selectedTopTab == 2) FontWeight.Bold else FontWeight.Medium)
                }
            )
        }

        Box("""
s2 = re.sub(pattern, replacement, s2, count=1, flags=re.DOTALL)
s2 = s2.replace("selectedTopTab == 1", "selectedTopTab == 2").replace("onClick = { selectedTopTab = 1 }", "onClick = { selectedTopTab = 2 }")
s2 = s2.replace("selected = selectedTopTab == 2,\n                onClick = { selectedTopTab = 2 },\n                text = { Text(\"Completed\"", "selected = selectedTopTab == 1,\n                onClick = { selectedTopTab = 1 },\n                text = { Text(\"Completed\"")
if "CompletedCloudMatchesTab" not in s2:
    s2 = s2.replace("if (selectedTopTab == 0) {", "if (selectedTopTab == 1) { CompletedCloudMatchesTab(onOpenMatch = { viewModel.watchMatchByCode(it) }) } else if (selectedTopTab == 0) {", 1)
open(p2, "w").write(s2)

for path in glob.glob("app/src/main/java/**/*.kt", recursive=True):
    txt = open(path).read()
    if "Could not load selected image" in txt and "openInputStream" in txt:
        txt = txt.replace("context.contentResolver.openInputStream(imageUri)", "runCatching { context.contentResolver.openInputStream(imageUri) }.getOrNull() ?: runCatching { java.io.File(imageUri.path ?: \"\").inputStream() }.getOrNull()")
        open(path, "w").write(txt)
    if "ActivityResultContracts.PickVisualMedia" in txt and "crop_safe_" not in txt:
        txt = txt.replace("onResult = { uri ->", "onResult = { rawUri -> val uri = rawUri?.let { u -> runCatching { val f = java.io.File(context.cacheDir, \"crop_safe_${System.currentTimeMillis()}.jpg\"); context.contentResolver.openInputStream(u)?.use { inp -> f.outputStream().use { out -> inp.copyTo(out) } }; android.net.Uri.fromFile(f) }.getOrDefault(u) };")
        open(path, "w").write(txt)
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

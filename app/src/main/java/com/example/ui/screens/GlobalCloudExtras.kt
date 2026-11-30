package com.example.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.example.data.local.CricscoreDatabase
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

private const val DB_ID = "ai-studio-android-crickets-0d5211b4-9b9d-49a5-a2db-0e35a9cfd9f7"
private fun targetDb(): FirebaseFirestore = FirebaseFirestore.getInstance(DB_ID)

data class CompletedMatchItem(
    val code: String,
    val host: String,
    val visitor: String,
    val summary: String,
    val admin: String,
    val inn1: String,
    val inn2: String
)

@Composable
fun CompletedCloudMatchesTab(onOpenMatch: (String) -> Unit) {
    val ctx = LocalContext.current
    var list by remember { mutableStateOf<List<CompletedMatchItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var search by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        val merged = linkedMapOf<String, CompletedMatchItem>()
        try {
            val localMatches = withContext(Dispatchers.IO) {
                CricscoreDatabase.getInstance(ctx.applicationContext).cricscoreDao().observeAllMatches().first()
            }
            for (m in localMatches) {
                if (m.isCompleted || m.resultSummary.isNotBlank()) {
                    val key = "${m.hostTeam}_${m.visitorTeam}_${m.resultSummary}".lowercase()
                    merged[key] = CompletedMatchItem("LOCAL-${m.id}", m.hostTeam, m.visitorTeam, m.resultSummary.ifBlank { "Completed" }, "This Device", "", "")
                }
            }
        } catch (_: Throwable) {}

        try {
            val snap = targetDb().collection("live_matches").limit(150).get().await()
            for (d in snap.documents) {
                val h = d.getString("hostTeam")?.trim().orEmpty()
                val v = d.getString("visitorTeam")?.trim().orEmpty()
                if (h.isEmpty() && v.isEmpty()) continue
                val res = d.getString("resultSummary")?.ifBlank { d.getString("chaseSummary") ?: "" } ?: ""
                val key = "${h}_${v}_${res}".lowercase()
                merged[key] = CompletedMatchItem(
                    code = d.id,
                    host = h.ifBlank { "Team A" },
                    visitor = v.ifBlank { "Team B" },
                    summary = res.ifBlank { "Live / Completed Match" },
                    admin = d.getString("adminName")?.ifBlank { "Admin" } ?: "Admin",
                    inn1 = d.getString("innings1Summary") ?: "",
                    inn2 = d.getString("innings2Summary") ?: ""
                )
            }
        } catch (_: Throwable) {}

        list = merged.values.toList()
        loading = false
    }

    val filtered = if (search.isBlank()) list else list.filter {
        it.host.contains(search, true) || it.visitor.contains(search, true) || it.code.contains(search, true) || it.admin.contains(search, true)
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize().widthIn(max = 680.dp),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item {
            OutlinedTextField(
                value = search,
                onValueChange = { search = it },
                placeholder = { Text("Search completed match, team, admin, code...") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (loading) {
            item { CircularProgressIndicator() }
        } else if (filtered.isEmpty()) {
            item { Text("No completed matches found yet.") }
        } else {
            items(filtered, key = { it.code }) { m ->
                Card(
                    modifier = Modifier.fillMaxWidth().clickable {
                        if (!m.code.startsWith("LOCAL-")) onOpenMatch(m.code)
                    },
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
                ) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("COMPLETED • ${m.code}", style = MaterialTheme.typography.labelSmall, color = Color(0xFF1B7A43), fontWeight = FontWeight.Bold)
                            if (!m.code.startsWith("LOCAL-")) {
                                Text("Tap for Scorecard →", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
                            }
                        }
                        Text("${m.host} vs ${m.visitor}", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                        if (m.inn1.isNotBlank()) Text(m.inn1, style = MaterialTheme.typography.bodySmall)
                        if (m.inn2.isNotBlank()) Text(m.inn2, style = MaterialTheme.typography.bodySmall)
                        Text(m.summary, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary)
                        Text("Admin: ${m.admin}", style = MaterialTheme.typography.labelSmall)
                    }
                }
            }
        }
    }
}

@Composable
fun AllAdminSavedPlayersBanner() {
    var players by remember { mutableStateOf<List<Triple<String, String, String>>>(emptyList()) }
    var q by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        try {
            val map = linkedMapOf<String, Triple<String, String, String>>()
            val db = targetDb()

            fun addPlayer(rawName: String?, team: String, info: String = "Saved Player") {
                val nm = rawName?.substringBefore("|")?.substringBefore(":")?.substringBefore("(")?.replace("*", "")?.trim().orEmpty()
                if (nm.isBlank() || nm.equals("Batter", true) || nm.equals("Batter 2", true) || nm.equals("Bowler", true)) return
                val k = nm.lowercase()
                val old = map[k]
                if (old == null || (old.third == "Saved Player" && info != "Saved Player")) {
                    map[k] = Triple(nm, team, info)
                }
            }

            for (d in db.collection("live_matches").limit(150).get().await().documents) {
                val h = d.getString("hostTeam") ?: "Team A"
                val v = d.getString("visitorTeam") ?: "Team B"
                val adm = d.getString("adminName")?.ifBlank { "Admin" } ?: "Admin"
                addPlayer(d.getString("strikerName"), "$h ($adm)", d.getString("strikerStats") ?: "Batter")
                addPlayer(d.getString("nonStrikerName"), "$h ($adm)", d.getString("nonStrikerStats") ?: "Batter")
                addPlayer(d.getString("bowlerName"), "$v ($adm)", d.getString("bowlerStats") ?: "Bowler")

                (d.get("battingCardLines") as? List<*>)?.forEach { line ->
                    val s = line as? String ?: return@forEach
                    val p = s.split("|")
                    val st = if (p.size >= 6) "Bat: ${p.getOrElse(1){"0"}}(${p.getOrElse(2){"0"}}b) • 4s:${p.getOrElse(3){"0"}} 6s:${p.getOrElse(4){"0"}} • SR:${p.getOrElse(5){"0"}}" else s.substringAfter(":", "").trim().ifBlank { "Played in $h vs $v" }
                    addPlayer(p.getOrElse(0) { "" }, "$h ($adm)", st)
                }
                (d.get("bowlingCardLines") as? List<*>)?.forEach { line ->
                    val s = line as? String ?: return@forEach
                    val p = s.split("|")
                    val st = if (p.size >= 6) "Bowl: ${p.getOrElse(1){"0"}}ov • M:${p.getOrElse(2){"0"}} • R:${p.getOrElse(3){"0"}} • W:${p.getOrElse(4){"0"}} • ER:${p.getOrElse(5){"0"}}" else s.substringAfter(":", "").trim().ifBlank { "Bowled in $h vs $v" }
                    addPlayer(p.getOrElse(0) { "" }, "$v ($adm)", st)
                }
            }

            for (u in db.collection("users").limit(100).get().await().documents) {
                val uName = u.getString("displayName") ?: u.getString("name") ?: u.getString("email")?.substringBefore("@") ?: "Admin"
                (u.get("savedTeams") as? List<*>)?.forEach { t ->
                    val tm = t as? Map<*, *> ?: return@forEach
                    val tn = (tm["name"] as? String) ?: "Saved Team"
                    (tm["players"] as? List<*>)?.forEach { pl ->
                        val pn = (pl as? Map<*, *>)?.get("name") as? String ?: (pl as? String) ?: ""
                        addPlayer(pn, "$tn ($uName)")
                    }
                }
            }

            players = map.values.toList()
        } catch (_: Throwable) {}
    }

    if (players.isNotEmpty()) {
        val shown = if (q.isBlank()) players else players.filter {
            it.first.contains(q, true) || it.second.contains(q, true) || it.third.contains(q, true)
        }
        Card(
            modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.secondaryContainer)
        ) {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("All App Players & Career (${players.size})", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                OutlinedTextField(

package com.example.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
    val inn2: String,
    val batLines: List<String> = emptyList(),
    val bowlLines: List<String> = emptyList()
)

@Composable
fun CompletedCloudMatchesTab(onOpenMatch: (String) -> Unit) {
    val ctx = LocalContext.current
    var list by remember { mutableStateOf<List<CompletedMatchItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var search by remember { mutableStateOf("") }
    var selectedMatch by remember { mutableStateOf<CompletedMatchItem?>(null) }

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
                val bat = (d.get("battingCardLines") as? List<*>)?.mapNotNull { it as? String }.orEmpty()
                val bowl = (d.get("bowlingCardLines") as? List<*>)?.mapNotNull { it as? String }.orEmpty()
                val key = "${h}_${v}_${res}_${d.id}".lowercase()
                merged[key] = CompletedMatchItem(
                    code = d.id,
                    host = h.ifBlank { "Team A" },
                    visitor = v.ifBlank { "Team B" },
                    summary = res.ifBlank { "Match Completed" },
                    admin = d.getString("adminName")?.ifBlank { "Admin" } ?: "Admin",
                    inn1 = d.getString("innings1Summary") ?: "",
                    inn2 = d.getString("innings2Summary") ?: "",
                    batLines = bat,
                    bowlLines = bowl
                )
            }
        } catch (_: Throwable) {}

        list = merged.values.toList()
        loading = false
    }

    selectedMatch?.let { m ->
        AlertDialog(
            onDismissRequest = { selectedMatch = null },
            title = { Text("${m.host} vs ${m.visitor} (${m.code})", fontWeight = FontWeight.Bold) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(m.summary, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
                    Text("Admin: ${m.admin}", style = MaterialTheme.typography.labelMedium)
                    if (m.inn1.isNotBlank()) Text("1st Innings: ${m.inn1}", style = MaterialTheme.typography.bodySmall)
                    if (m.inn2.isNotBlank()) Text("2nd Innings: ${m.inn2}", style = MaterialTheme.typography.bodySmall)
                    if (m.batLines.isNotEmpty()) {
                        HorizontalDivider()
                        Text("Batting Scorecard", fontWeight = FontWeight.Bold)
                        m.batLines.forEach { line ->
                            val p = line.split("|")
                            val txt = if (p.size >= 6) "${p.getOrElse(0){""}}: ${p.getOrElse(1){"0"}}(${p.getOrElse(2){"0"}}) • 4s:${p.getOrElse(3){"0"}} 6s:${p.getOrElse(4){"0"}}" else line
                            Text(txt, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                    if (m.bowlLines.isNotEmpty()) {
                        HorizontalDivider()
                        Text("Bowling Scorecard", fontWeight = FontWeight.Bold)
                        m.bowlLines.forEach { line ->
                            val p = line.split("|")
                            val txt = if (p.size >= 6) "${p.getOrElse(0){""}}: ${p.getOrElse(1){"0"}}ov • R:${p.getOrElse(3){"0"}} • W:${p.getOrElse(4){"0"}}" else line
                            Text(txt, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { selectedMatch = null }) { Text("Close") }
            }
        )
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
                placeholder = { Text("Search match, team, admin, code...") },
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
                    modifier = Modifier.fillMaxWidth().clickable { selectedMatch = m },
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
                ) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("COMPLETED • ${m.code}", style = MaterialTheme.typography.labelSmall, color = Color(0xFF1B7A43), fontWeight = FontWeight.Bold)
                            Text("Tap for Scorecard →", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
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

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
import com.example.data.local.MatchEntity
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

private const val DB_ID = "ai-studio-android-crickets-0d5211b4-9b9d-49a5-a2db-0e35a9cfd9f7"
private fun targetDb(): FirebaseFirestore = FirebaseFirestore.getInstance(DB_ID)

data class CompletedMatchItem(
    val code: String,
    val localId: Long = 0L,
    val host: String,
    val visitor: String,
    val summary: String,
    val admin: String,
    val inn1: String,
    val inn2: String,
    val batLines: List<String> = emptyList(),
    val bowlLines: List<String> = emptyList()
)

data class CloudPlayerCareer(
    val name: String,
    val teams: MutableSet<String> = linkedSetOf(),
    var matches: Int = 0,
    var runs: Int = 0,
    var balls: Int = 0,
    var fours: Int = 0,
    var sixes: Int = 0,
    var wickets: Int = 0,
    var runsConceded: Int = 0,
    val history: MutableList<String> = mutableListOf()
)

@Composable
fun CompletedCloudMatchesTab(onOpenMatch: (String) -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    var list by remember { mutableStateOf<List<CompletedMatchItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var search by remember { mutableStateOf("") }
    var fallbackMatch by remember { mutableStateOf<CompletedMatchItem?>(null) }

    LaunchedEffect(Unit) {
        val merged = linkedMapOf<String, CompletedMatchItem>()
        try {
            val localMatches = withContext(Dispatchers.IO) {
                CricscoreDatabase.getInstance(ctx.applicationContext).cricscoreDao().observeAllMatches().first()
            }
            for (m in localMatches) {
                if (m.isCompleted || m.resultSummary.isNotBlank()) {
                    merged.put("local_${m.id}", CompletedMatchItem("LOCAL-${m.id}", m.id, m.hostTeam, m.visitorTeam, m.resultSummary.ifBlank { "Completed" }, "This Device", "", ""))
                }
            }
        } catch (_: Throwable) {}

        val db = targetDb()
        for (col in listOf("live_matches", "matches", "completed_matches")) {
            try {
                for (d in db.collection(col).limit(500).get().await().documents) {
                    val h = (d.getString("hostTeam") ?: d.getString("teamA") ?: d.getString("team1") ?: "").trim()
                    val v = (d.getString("visitorTeam") ?: d.getString("teamB") ?: d.getString("team2") ?: "").trim()
                    val res = (d.getString("resultSummary") ?: d.getString("chaseSummary") ?: d.getString("statusText") ?: "").trim()
                    val bat = (d.get("battingCardLines") as? List<*>)?.mapNotNull { it as? String }.orEmpty()
                    val bowl = (d.get("bowlingCardLines") as? List<*>)?.mapNotNull { it as? String }.orEmpty()
                    merged.put("${col}_${d.id}", CompletedMatchItem(d.id, 0L, h.ifBlank { "Team A" }, v.ifBlank { "Team B" }, res.ifBlank { "Completed Match" }, d.getString("adminName")?.ifBlank { "Admin" } ?: "Admin", d.getString("innings1Summary") ?: "", d.getString("innings2Summary") ?: "", bat, bowl))
                }
            } catch (_: Throwable) {}
        }
        list = merged.values.toList()
        loading = false
    }

    fallbackMatch?.let { m ->
        AlertDialog(
            onDismissRequest = { fallbackMatch = null },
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
                            Text(if (p.size >= 6) p.getOrElse(0){""} + ": " + p.getOrElse(1){"0"} + "(" + p.getOrElse(2){"0"} + ") • 4s:" + p.getOrElse(3){"0"} + " 6s:" + p.getOrElse(4){"0"} else line, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                    if (m.bowlLines.isNotEmpty()) {
                        HorizontalDivider()
                        Text("Bowling Scorecard", fontWeight = FontWeight.Bold)
                        m.bowlLines.forEach { line ->
                            val p = line.split("|")
                            Text(if (p.size >= 6) p.getOrElse(0){""} + ": " + p.getOrElse(1){"0"} + "ov • R:" + p.getOrElse(3){"0"} + " • W:" + p.getOrElse(4){"0"} else line, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { fallbackMatch = null }) { Text("Close") } }
        )
    }

    val filtered = if (search.isBlank()) list else list.filter {
        it.host.contains(search, true) || it.visitor.contains(search, true) || it.code.contains(search, true) ||
        it.admin.contains(search, true) || it.summary.contains(search, true) ||
        it.batLines.any { b -> b.contains(search, true) } || it.bowlLines.any { b -> b.contains(search, true) }
    }

    LazyColumn(Modifier.fillMaxSize().widthIn(max = 680.dp), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { OutlinedTextField(value = search, onValueChange = { search = it }, placeholder = { Text("Search match, team, player (e.g. Virat Kohli)...") }, singleLine = true, modifier = Modifier.fillMaxWidth()) }
        if (loading) item { CircularProgressIndicator() }
        else if (filtered.isEmpty()) item { Text("No completed matches found.") }
        else items(filtered, key = { "${it.code}_${it.localId}_${it.host}_${it.visitor}" }) { m ->
            Card(
                modifier = Modifier.fillMaxWidth().clickable {
                    scope.launch {
                        try {
                            val dao = CricscoreDatabase.getInstance(ctx.applicationContext).cricscoreDao()
                            var targetId = m.localId
                            if (targetId == 0L) {
                                val existing = withContext(Dispatchers.IO) { dao.observeAllMatches().first() }.firstOrNull { it.hostTeam.equals(m.host, true) && it.visitorTeam.equals(m.visitor, true) && it.resultSummary == m.summary }
                                targetId = existing?.id ?: withContext(Dispatchers.IO) {
                                    dao.insertMatch(MatchEntity(hostTeam = m.host, visitorTeam = m.visitor, tossWinner = m.host, optedTo = "Bat", totalOvers = 20, isCompleted = true, resultSummary = m.summary))
                                }
                            }
                            if (targetId > 0L) onOpenMatch("DETAIL:$targetId") else fallbackMatch = m
                        } catch (_: Throwable) { fallbackMatch = m }
                    }
                },
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceVariant)
            ) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("COMPLETED • ${m.code}", style = MaterialTheme.typography.labelSmall, color = Color(0xFF1B7A43), fontWeight = FontWeight.Bold)
                        Text("Open Full Scorecard →", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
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

@Composable
fun AllAdminSavedPlayersBanner() {
    var players by remember { mutableStateOf<List<CloudPlayerCareer>>(emptyList()) }
    var q by remember { mutableStateOf("") }
    var selectedPlayer by remember { mutableStateOf<CloudPlayerCareer?>(null) }

    LaunchedEffect(Unit) {
        try {
            val map = linkedMapOf<String, CloudPlayerCareer>()
            val db = targetDb()

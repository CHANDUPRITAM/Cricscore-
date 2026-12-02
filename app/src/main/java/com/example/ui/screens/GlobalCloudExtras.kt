package com.example.ui.screens

import android.content.Context
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.example.R
import com.example.data.cloud.LiveMatchDoc
import com.example.data.cloud.LiveMatchPlayerHint
import com.example.data.cloud.PlayerCareerDoc
import com.example.data.cloud.extractPlayerHints
import com.example.data.cloud.toInningsScorecard
import com.example.viewmodel.SpectatorSearchPlayerItem
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext

// Older Firestore database that also holds match data (read-only, best effort).
private const val LEGACY_DB_ID = "ai-studio-android-crickets-0d5211b4-9b9d-49a5-a2db-0e35a9cfd9f7"

data class GlobalMatchItem(
    val key: String,
    val code: String,
    val isMainDb: Boolean,
    val doc: LiveMatchDoc
) {
    val title: String
        get() = "${doc.hostTeam.ifBlank { "Team A" }} vs ${doc.visitorTeam.ifBlank { "Team B" }}"
    val result: String
        get() = doc.resultSummary.ifBlank { doc.chaseSummary }.ifBlank { "Match completed" }
}

data class GlobalPlayerCareer(
    val name: String,
    val teams: List<String>,
    val role: String,
    val matches: Int,
    val battingInnings: Int,
    val runs: Int,
    val balls: Int,
    val fours: Int,
    val sixes: Int,
    val highScore: Int,
    val wickets: Int,
    val ballsBowled: Int,
    val runsConceded: Int,
    val history: List<String>,
    val lastShareCode: String,
    val lastMatchTitle: String
)

data class GlobalCloudData(
    val completedMatches: List<GlobalMatchItem>,
    val players: List<GlobalPlayerCareer>
)

private class PlayerAcc(val name: String) {
    val teams = linkedSetOf<String>()
    var matches = 0
    var battingInnings = 0
    var runs = 0
    var balls = 0
    var fours = 0
    var sixes = 0
    var highScore = 0
    var wickets = 0
    var ballsBowled = 0
    var runsConceded = 0
    val history = mutableListOf<String>()
    var lastCode = ""
    var lastTitle = ""
}

private fun gceOversToBalls(overs: String): Int {
    val parts = overs.trim().split(".")
    val whole = parts.getOrNull(0)?.trim()?.toIntOrNull() ?: 0
    val frac = parts.getOrNull(1)?.trim()?.toIntOrNull() ?: 0
    return whole * 6 + frac
}

private fun gceSummary(g: GlobalPlayerCareer): String {
    return "${g.matches}M • ${g.runs} runs • ${g.wickets} wkts"
}

private suspend fun readLiveMatchDocs(db: FirebaseFirestore): List<LiveMatchDoc> {
    val collection = db.collection("live_matches")
    val snapshot = try {
        collection.limit(500).get().await()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        try {
            collection.whereEqualTo("sharingEnabled", true).limit(500).get().await()
        } catch (e2: CancellationException) {
            throw e2
        } catch (e2: Exception) {
            return emptyList()
        }
    }
    return snapshot.documents.mapNotNull { d ->
        try {
            d.toObject(LiveMatchDoc::class.java)
        } catch (e: Exception) {
            null
        }
    }
}

/**
 * Loads every match the app is allowed to read (current + older database) and builds
 * the completed-matches list and a full career record for every player.
 */
suspend fun loadGlobalCloudData(context: Context): GlobalCloudData {
    val appContext = context.applicationContext
    val sources = mutableListOf<Pair<Boolean, FirebaseFirestore>>()
    try {
        sources.add(true to FirebaseFirestore.getInstance(appContext.getString(R.string.firestore_database_id)))
    } catch (e: Exception) {
        // ignore
    }
    try {
        sources.add(false to FirebaseFirestore.getInstance(LEGACY_DB_ID))
    } catch (e: Exception) {
        // ignore
    }

    val seen = linkedMapOf<String, GlobalMatchItem>()
    for ((isMain, db) in sources) {
        val list: List<LiveMatchDoc> = try {
            readLiveMatchDocs(db)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            emptyList()
        }
        for (doc in list) {
            if (doc.shareCode.isBlank()) continue
            val identity = if (doc.adminId.isNotBlank()) {
                "${doc.adminId}|${doc.localMatchId}|${doc.hostTeam}|${doc.visitorTeam}"
            } else {
                "code_${doc.shareCode}"
            }
            if (seen.containsKey(identity)) continue
            val key = (if (isMain) "main_" else "legacy_") + doc.shareCode
            seen[identity] = GlobalMatchItem(key, doc.shareCode, isMain, doc)
        }
    }
    val items = seen.values.toList()
    return withContext(Dispatchers.Default) { buildGlobalData(items) }
}

private fun buildGlobalData(items: List<GlobalMatchItem>): GlobalCloudData {
    val completed = items
        .filter {
            val st = it.doc.matchStatus.uppercase()
            st == "COMPLETED" ||
                (it.doc.resultSummary.isNotBlank() && st != "LIVE" && st != "INNINGS_BREAK")
        }
        .sortedByDescending { it.doc.updatedAt?.seconds ?: 0L }

    val accs = linkedMapOf<String, PlayerAcc>()
    for (item in items) {
        val doc = item.doc
        val title = item.title
        val perMatch = linkedMapOf<String, MutableList<String>>()

        fun touch(rawName: String, team: String): PlayerAcc? {
            val clean = PlayerCareerDoc.cleanName(rawName)
            if (clean.isBlank()) return null
            val key = clean.lowercase()
            val acc = accs.getOrPut(key) { PlayerAcc(clean) }
            if (team.isNotBlank()) acc.teams.add(team)
            if (!perMatch.containsKey(key)) {
                perMatch[key] = mutableListOf()
                acc.matches += 1
                acc.lastCode = item.code
                acc.lastTitle = title
            }
            return acc
        }

        for (n in 1..2) {
            val inn = try {
                doc.toInningsScorecard(n)
            } catch (e: Exception) {
                null
            }
            if (inn == null || !inn.isStarted) continue

            for (b in inn.batters) {
                val acc = touch(b.name, inn.battingTeam) ?: continue
                val r = b.runs.trim().toIntOrNull() ?: 0
                val bl = b.balls.trim().toIntOrNull() ?: 0
                val f = b.fours.trim().toIntOrNull() ?: 0
                val s = b.sixes.trim().toIntOrNull() ?: 0
                if (bl > 0 || r > 0) {
                    acc.battingInnings += 1
                    acc.runs += r
                    acc.balls += bl
                    acc.fours += f
                    acc.sixes += s
                    if (r > acc.highScore) acc.highScore = r
                    perMatch[PlayerCareerDoc.cleanName(b.name).lowercase()]
                        ?.add("Bat $r($bl) 4s:$f 6s:$s")
                }
            }
            for (bw in inn.bowlers) {
                val acc = touch(bw.name, inn.bowlingTeam) ?: continue
                val bb = gceOversToBalls(bw.overs)
                val rc = bw.runs.trim().toIntOrNull() ?: 0
                val wk = bw.wickets.trim().toIntOrNull() ?: 0
                if (bb > 0 || rc > 0 || wk > 0) {
                    acc.ballsBowled += bb
                    acc.runsConceded += rc
                    acc.wickets += wk
                    perMatch[PlayerCareerDoc.cleanName(bw.name).lowercase()]
                        ?.add("Bowl $wk/$rc (${bw.overs} ov)")
                }
            }
        }

        val hints: List<LiveMatchPlayerHint> = try {
            doc.extractPlayerHints()
        } catch (e: Exception) {
            emptyList()
        }
        for (h in hints) {
            touch(h.playerName, h.teamName)
        }

        for ((key, perfs) in perMatch) {
            val acc = accs[key] ?: continue
            val line = if (perfs.isEmpty()) {
                "$title (${item.code})"
            } else {
                "$title (${item.code}): " + perfs.joinToString(" • ")
            }
            acc.history.add(line)
        }
    }

    val players = accs.values.map { a ->
        val role = when {
            a.ballsBowled > 0 && a.battingInnings > 0 -> "All-Rounder"
            a.ballsBowled > 0 -> "Bowler"
            else -> "Batter"
        }
        GlobalPlayerCareer(
            name = a.name,
            teams = a.teams.toList(),
            role = role,
            matches = a.matches,
            battingInnings = a.battingInnings,
            runs = a.runs,
            balls = a.balls,
            fours = a.fours,
            sixes = a.sixes,
            highScore = a.highScore,
            wickets = a.wickets,
            ballsBowled = a.ballsBowled,
            runsConceded = a.runsConceded,
            history = a.history.toList(),
            lastShareCode = a.lastCode,
            lastMatchTitle = a.lastTitle
        )
    }.sortedWith(
        compareByDescending<GlobalPlayerCareer> { it.matches }
            .thenByDescending { it.runs + it.wickets * 20 }
            .thenBy { it.name.lowercase() }
    )

    return GlobalCloudData(completedMatches = completed, players = players)
}

/** Adds every player found in all matches to the list the Players tab already shows. */
fun mergeGlobalPlayers(
    base: List<SpectatorSearchPlayerItem>,
    global: List<GlobalPlayerCareer>
): List<SpectatorSearchPlayerItem> {
    val byName = linkedMapOf<String, SpectatorSearchPlayerItem>()
    base.forEach { byName[it.playerName.lowercase()] = it }
    global.forEach { g ->
        val key = g.name.lowercase()
        val existing = byName[key]
        if (existing == null) {
            byName[key] = SpectatorSearchPlayerItem(
                playerName = g.name,
                teamName = g.teams.lastOrNull().orEmpty().ifBlank { "Squad" },
                role = g.role,
                photoBase64 = "",
                shareCode = g.lastShareCode,
                matchTitle = g.lastMatchTitle,
                quickStatsSummary = gceSummary(g),
                matchesPlayed = g.matches,
                runsScored = g.runs,
                wicketsTaken = g.wickets,
                isFromWatchedMatch = false
            )
        } else if (g.matches > existing.matchesPlayed) {
            byName[key] = existing.copy(
                matchesPlayed = g.matches,
                runsScored = maxOf(existing.runsScored, g.runs),
                wicketsTaken = maxOf(existing.wicketsTaken, g.wickets),
                quickStatsSummary = gceSummary(g)
            )
        }
    }
    return byName.values.sortedWith(
        compareByDescending<SpectatorSearchPlayerItem> { it.matchesPlayed }
            .thenBy { it.playerName.lowercase() }
    )
}

fun filterPlayerItems(
    items: List<SpectatorSearchPlayerItem>,
    rawQuery: String
): List<SpectatorSearchPlayerItem> {
    val q = rawQuery.trim().lowercase()
    if (q.isEmpty()) return items
    return items.filter { item ->
        item.playerName.lowercase().contains(q) ||
            item.teamName.lowercase().contains(q) ||
            item.role.lowercase().contains(q) ||
            item.matchTitle.lowercase().contains(q)
    }.sortedWith(
        compareByDescending<SpectatorSearchPlayerItem> { it.playerName.lowercase().startsWith(q) }
            .thenBy { it.playerName.lowercase() }
    )
}

@Composable
fun GlobalCompletedMatchesTab(
    matches: List<GlobalMatchItem>,
    loading: Boolean,
    onOpen: (GlobalMatchItem) -> Unit
) {
    var search by remember { mutableStateOf("") }
    val filtered = remember(matches, search) {
        val q = search.trim()
        if (q.isEmpty()) {
            matches
        } else {
            matches.filter { m ->
                m.title.contains(q, ignoreCase = true) ||
                    m.code.contains(q, ignoreCase = true) ||
                    m.doc.adminName.contains(q, ignoreCase = true) ||
                    m.result.contains(q, ignoreCase = true)
            }
        }
    }

    LazyColumn(
        modifier = Modifier
            .fillMaxSize()
            .widthIn(max = 680.dp),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        item(key = "completed_search") {
            OutlinedTextField(
                value = search,
                onValueChange = { search = it },
                placeholder = { Text("Search match, team or admin...") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
        }
        if (loading) {
            item(key = "completed_loading") {
                CircularProgressIndicator()
            }
        } else if (filtered.isEmpty()) {
            item(key = "completed_empty") {
                Text(
                    text = "No completed matches found.",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        } else {
            items(filtered, key = { it.key }) { m ->
                Card(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpen(m) },
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)
                ) {
                    Column(
                        modifier = Modifier.padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Text(
                            text = m.title,
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.Bold
                        )
                        Text(
                            text = m.result,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.Bold,
                            color = MaterialTheme.colorScheme.primary
                        )
                        if (m.doc.innings1Summary.isNotBlank()) {
                            Text(
                                text = m.doc.innings1Summary,
                                style = MaterialTheme.typography.bodySmall
                            )
                        }
                        if (m.doc.innings2Summary.isNotBlank()) {
                            Text(
                                text = m.doc.innings2Summary,
                                style = MaterialTheme.typography.bodySmall
                            )
                        }
                        Text(
                            text = "Admin: ${m.doc.adminName.ifBlank { "Admin" }} • Code: ${m.code}",
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }
        }
    }
}

@Composable
fun GlobalMatchDetailDialog(
    match: GlobalMatchItem,
    onDismiss: () -> Unit,
    onWatchLive: (String) -> Unit
) {
    val doc = match.doc
    val cards = remember(match) {
        (1..2).mapNotNull { n ->
            try {
                doc.toInningsScorecard(n)
            } catch (e: Exception) {
                null
            }
        }.filter { it.isStarted }
    }
    val canWatch = match.isMainDb && doc.sharingEnabled

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("${match.title} (${match.code})", fontWeight = FontWeight.Bold) },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text(
                    text = match.result,
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.primary
                )
                if (doc.tossSummary.isNotBlank()) {
                    Text(doc.tossSummary, style = MaterialTheme.typography.bodySmall)
                }
                Text(
                    text = "Admin: ${doc.adminName.ifBlank { "Admin" }}",
                    style = MaterialTheme.typography.labelMedium
                )
                cards.forEach { inn ->
                    HorizontalDivider()
                    Text(
                        text = "${inn.battingTeam}: ${inn.totalRuns}/${inn.wickets} (${inn.oversDisplay} ov)",
                        fontWeight = FontWeight.Bold
                    )
                    inn.batters.forEach { b ->
                        Text(
                            text = "${b.name}: ${b.runs}(${b.balls}) • 4s:${b.fours} 6s:${b.sixes}",
                            style = MaterialTheme.typography.bodySmall
                        )
                    }
                    inn.bowlers.forEach { bw ->
                        Text(
                            text = "${bw.name}: ${bw.overs} ov • R:${bw.runs} • W:${bw.wickets}",
                            style = MaterialTheme.typography.bodySmall
                        )
                    }
                }
            }
        },
        confirmButton = {
            if (canWatch) {
                TextButton(onClick = { onWatchLive(match.code) }) { Text("Open live view") }
            } else {
                TextButton(onClick = onDismiss) { Text("Close") }
            }
        },
        dismissButton = {
            if (canWatch) {
                TextButton(onClick = onDismiss) { Text("Close") }
            }
        }
    )
}

@Composable
private fun GceStatRow(label: String, value: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Text(text = label, style = MaterialTheme.typography.bodyMedium)
        Text(
            text = value,
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Bold
        )
    }
}

@Composable
fun GlobalPlayerCareerDialog(
    player: GlobalPlayerCareer,
    onDismiss: () -> Unit,
    onOpenDetailed: (() -> Unit)? = null
) {
    val strikeRate = if (player.balls > 0) player.runs * 100.0 / player.balls else 0.0
    val oversText = "${player.ballsBowled / 6}.${player.ballsBowled % 6}"
    val economy = if (player.ballsBowled > 0) player.runsConceded * 6.0 / player.ballsBowled else 0.0

    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Column {
                Text(text = player.name, fontWeight = FontWeight.Bold)
                Text(
                    text = player.teams.joinToString(", ") + " • " + player.role,
                    style = MaterialTheme.typography.labelMedium
                )
            }
        },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text(
                    text = "Batting",
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.primary
                )
                GceStatRow("Matches", player.matches.toString())
                GceStatRow("Innings", player.battingInnings.toString())
                GceStatRow("Runs", player.runs.toString())
                GceStatRow("Balls", player.balls.toString())
                GceStatRow("Highest", player.highScore.toString())
                GceStatRow("Fours / Sixes", "${player.fours} / ${player.sixes}")
                GceStatRow("Strike rate", "%.1f".format(strikeRate))
                HorizontalDivider()
                Text(
                    text = "Bowling",
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.primary
                )
                GceStatRow("Overs", oversText)
                GceStatRow("Runs conceded", player.runsConceded.toString())
                GceStatRow("Wickets", player.wickets.toString())
                GceStatRow("Economy", "%.2f".format(economy))
                if (player.history.isNotEmpty()) {
                    HorizontalDivider()
                    Text(
                        text = "Match by match",
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.primary
                    )
                    player.history.forEach { line ->
                        Text(text = line, style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("Close") }
        },
        dismissButton = {
            if (onOpenDetailed != null) {
                TextButton(onClick = onOpenDetailed) { Text("Detailed sheet") }
            }
        }
    )
}

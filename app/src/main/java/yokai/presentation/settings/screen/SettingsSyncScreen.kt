package yokai.presentation.settings.screen

import android.content.Context
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import dev.icerock.moko.resources.StringResource
import dev.icerock.moko.resources.compose.stringResource
import eu.kanade.tachiyomi.core.storage.preference.collectAsState
import eu.kanade.tachiyomi.util.compose.LocalDialogHostState
import eu.kanade.tachiyomi.util.compose.currentOrThrow
import eu.kanade.tachiyomi.util.relativeTimeSpanString
import eu.kanade.tachiyomi.util.system.toast
import kotlinx.collections.immutable.persistentListOf
import kotlinx.coroutines.launch
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import yokai.domain.DialogHostState
import yokai.i18n.MR
import yokai.presentation.component.preference.Preference
import yokai.presentation.settings.ComposableSettings
import yokai.sync.SyncManager
import yokai.sync.SyncPreferences
import yokai.sync.SyncSecrets
import yokai.sync.SyncWorker

/** The WebDAV sync (docs/extensions-and-sync): the server, whether to sync and the book files, the last outcome. */
object SettingsSyncScreen : ComposableSettings() {

    private fun readResolve(): Any = SettingsSyncScreen

    @Composable
    override fun getTitleRes(): StringResource = MR.strings.sync_title

    @Composable
    override fun getPreferences(): List<Preference> {
        val prefs = remember { Injekt.get<SyncPreferences>() }
        val manager = remember { Injekt.get<SyncManager>() }
        val context = LocalContext.current
        val scope = rememberCoroutineScope()
        val dialogs = LocalDialogHostState.currentOrThrow
        val url by prefs.serverUrl().collectAsState()
        val user by prefs.user().collectAsState()
        val enabled by prefs.enabled().collectAsState()
        val last by prefs.lastSync().collectAsState()
        val error by prefs.lastError().collectAsState()
        val conflicts by prefs.lastConflicts().collectAsState()
        val fileProblems by prefs.lastFileProblems().collectAsState()
        val readifyEnabled by prefs.readifyEnabled().collectAsState()
        val readifyFolder by prefs.readifyFolder().collectAsState()
        val readifyLast by prefs.lastReadify().collectAsState()

        val status = buildList {
            if (error.isNotBlank()) {
                add(stringResource(MR.strings.sync_last_error, error))
            } else {
                add(stringResource(MR.strings.sync_last, relativeTimeSpanString(last)))
            }
            if (conflicts.isNotEmpty()) add(stringResource(MR.strings.sync_conflicts, conflicts.sorted().joinToString("、")))
            if (fileProblems.isNotEmpty()) {
                add(stringResource(MR.strings.sync_file_problems, fileProblems.size, fileProblems.sorted().first()))
            }
        }.joinToString("\n")

        // The last exchange with Readify ("<time>|ok|<paired>|<taken>|<sent>", "<time>|missing", "<time>|error|<message>").
        val readifyParts = readifyLast.split('|')
        val readifyTime = readifyParts.getOrNull(0)?.toLongOrNull()?.let { relativeTimeSpanString(it) }
        val readifyStatus = when (readifyParts.getOrNull(1)) {
            "ok" -> stringResource(
                MR.strings.sync_readify_last, readifyTime ?: "",
                readifyParts.getOrNull(2)?.toIntOrNull() ?: 0, readifyParts.getOrNull(3)?.toIntOrNull() ?: 0,
                readifyParts.getOrNull(4)?.toIntOrNull() ?: 0,
            )
            "missing" -> stringResource(MR.strings.sync_readify_missing, readifyFolder)
            "error" -> stringResource(MR.strings.sync_readify_error, readifyTime ?: "", readifyParts.drop(2).joinToString("|"))
            else -> stringResource(MR.strings.sync_readify_summary)
        }

        return persistentListOf(
            Preference.PreferenceItem.TextPreference(
                title = stringResource(MR.strings.sync_server),
                subtitle = if (url.isBlank()) stringResource(MR.strings.sync_server_not_set) else "$user · $url",
                onClick = { scope.launch { dialogs.awaitSyncAccount(context, prefs, manager) } },
            ),
            Preference.PreferenceItem.SwitchPreference(
                pref = prefs.enabled(),
                title = stringResource(MR.strings.sync_enable),
                enabled = url.isNotBlank(),
            ),
            Preference.PreferenceItem.SwitchPreference(
                pref = prefs.syncFiles(),
                title = stringResource(MR.strings.sync_files),
                subtitle = stringResource(MR.strings.sync_files_summary),
            ),
            Preference.PreferenceItem.SwitchPreference(
                pref = prefs.filesUnmeteredOnly(),
                title = stringResource(MR.strings.sync_files_unmetered),
            ),
            Preference.PreferenceItem.TextPreference(
                title = stringResource(MR.strings.sync_now),
                subtitle = status,
                enabled = enabled && url.isNotBlank(),
                onClick = {
                    context.toast(MR.strings.sync_started)
                    SyncWorker.library(context)
                },
            ),
            Preference.PreferenceItem.InfoPreference(stringResource(MR.strings.sync_info)),
            Preference.PreferenceItem.SwitchPreference(
                pref = prefs.readifyEnabled(),
                title = stringResource(MR.strings.sync_readify),
                subtitle = readifyStatus,
                enabled = url.isNotBlank(),
            ),
            Preference.PreferenceItem.EditTextPreference(
                pref = prefs.readifyFolder(),
                title = stringResource(MR.strings.sync_readify_folder),
                enabled = readifyEnabled && url.isNotBlank(),
                onValueChanged = { folder ->
                    // Another folder is another file: its books are paired again.
                    if (folder.trim() != readifyFolder.trim()) manager.resetReadify()
                    true
                },
            ),
            Preference.PreferenceItem.InfoPreference(stringResource(MR.strings.sync_readify_info)),
        )
    }
}

/** The server's address, account and password; the password is kept encrypted ([SyncSecrets]). */
private suspend fun DialogHostState.awaitSyncAccount(context: Context, prefs: SyncPreferences, manager: SyncManager): Unit =
    dialog { cont ->
        var url by remember { mutableStateOf(prefs.serverUrl().get()) }
        var user by remember { mutableStateOf(prefs.user().get()) }
        var password by remember { mutableStateOf(SyncSecrets.decrypt(prefs.passwordCipher().get()) ?: "") }
        var message by remember { mutableStateOf<String?>(null) }
        var busy by remember { mutableStateOf(false) }
        val scope = rememberCoroutineScope()
        val httpsOnly = stringResource(MR.strings.sync_https_only)
        val testing = stringResource(MR.strings.sync_testing)
        val ok = stringResource(MR.strings.sync_test_ok)
        val failed = stringResource(MR.strings.sync_test_failed)
        fun valid() = url.trim().startsWith("https://", ignoreCase = true)

        AlertDialog(
            onDismissRequest = { if (!busy) cont.cancel() },
            title = { Text(stringResource(MR.strings.sync_account_title)) },
            text = {
                Column {
                    OutlinedTextField(
                        value = url,
                        onValueChange = { url = it },
                        label = { Text(stringResource(MR.strings.sync_url)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    )
                    OutlinedTextField(
                        value = user,
                        onValueChange = { user = it },
                        label = { Text(stringResource(MR.strings.sync_user)) },
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text(stringResource(MR.strings.sync_password)) },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                    )
                    Spacer(Modifier.height(8.dp))
                    Text(stringResource(MR.strings.sync_account_changed), style = MaterialTheme.typography.bodySmall)
                    message?.let {
                        Spacer(Modifier.height(8.dp))
                        Text(it, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !busy,
                    onClick = {
                        if (!valid()) {
                            message = httpsOnly
                            return@TextButton
                        }
                        val newUrl = url.trim()
                        if (newUrl != prefs.serverUrl().get() || user != prefs.user().get()) manager.reset()
                        prefs.serverUrl().set(newUrl)
                        prefs.user().set(user)
                        prefs.passwordCipher().set(SyncSecrets.encrypt(password))
                        if (prefs.enabled().get()) SyncWorker.library(context)
                        cont.cancel()
                    },
                ) { Text(stringResource(MR.strings.sync_save)) }
            },
            dismissButton = {
                TextButton(
                    enabled = !busy,
                    onClick = {
                        if (!valid()) {
                            message = httpsOnly
                            return@TextButton
                        }
                        busy = true
                        message = testing
                        scope.launch {
                            val problem = manager.test(url.trim(), user, password)
                            message = if (problem == null) ok else failed.replace("%s", problem)
                            busy = false
                        }
                    },
                ) { Text(stringResource(MR.strings.sync_test)) }
            },
        )
    }

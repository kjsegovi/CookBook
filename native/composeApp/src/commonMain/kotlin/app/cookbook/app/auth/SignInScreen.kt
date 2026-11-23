package app.cookbook.app.auth

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_arrow_right
import app.cookbook.app.resources.ic_book_open
import app.cookbook.app.resources.ic_eye
import app.cookbook.app.resources.ic_eye_off
import app.cookbook.app.resources.ic_lock_keyhole
import app.cookbook.app.resources.ic_mail
import app.cookbook.app.theme.CardShape
import app.cookbook.app.theme.CookbookTheme
import org.jetbrains.compose.resources.painterResource

private enum class Mode { SignIn, Forgot }

/** The website's `Login` (src/app.tsx): sign in, or ask for a password reset link. */
@Composable
fun SignInScreen(viewModel: AuthViewModel, error: String?, onCancel: (() -> Unit)? = null) {
    val colors = CookbookTheme.colors
    val busy by viewModel.busy.collectAsStateWithLifecycle()
    val notice by viewModel.notice.collectAsStateWithLifecycle()
    var mode by rememberSaveable { mutableStateOf(Mode.SignIn) }
    var email by rememberSaveable { mutableStateOf("") }
    var password by rememberSaveable { mutableStateOf("") }
    var showPassword by rememberSaveable { mutableStateOf(false) }

    fun changeMode(next: Mode) { mode = next; viewModel.clearMessages() }
    val canSubmit = !busy && email.isNotBlank() && (mode == Mode.Forgot || password.isNotEmpty())
    fun submit() {
        if (!canSubmit) return
        if (mode == Mode.SignIn) viewModel.signIn(email, password) else viewModel.sendReset(email)
    }

    Box(
        Modifier.fillMaxSize().background(colors.paper).safeDrawingPadding().imePadding()
            .verticalScroll(rememberScrollState()),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(Modifier.widthIn(max = 440.dp).fillMaxWidth().padding(horizontal = 24.dp, vertical = 28.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier.size(40.dp).background(colors.green, CardShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(painterResource(Res.drawable.ic_book_open), null, tint = colors.surface, modifier = Modifier.size(24.dp))
                }
                Spacer(Modifier.size(10.dp))
                Text(
                    buildAnnotatedString {
                        append("CookBook")
                        withStyle(SpanStyle(color = colors.green)) { append(".") }
                    },
                    style = MaterialTheme.typography.headlineSmall,
                    color = colors.ink,
                )
            }
            Spacer(Modifier.height(40.dp))
            Box(
                Modifier.size(48.dp).background(colors.wash, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(painterResource(Res.drawable.ic_lock_keyhole), null, tint = colors.green, modifier = Modifier.size(22.dp))
            }
            Spacer(Modifier.height(18.dp))
            Text(
                if (mode == Mode.SignIn) "Welcome to your kitchen." else "A fresh start.",
                style = MaterialTheme.typography.headlineLarge,
                color = colors.ink,
            )
            Spacer(Modifier.height(8.dp))
            Text(
                if (mode == Mode.SignIn) "Your keepers, your weekly plans, and a little less “what’s for dinner?”"
                else "Enter your email and we’ll send you a link to reset your password.",
                style = MaterialTheme.typography.bodyLarge,
                color = colors.muted,
            )
            Spacer(Modifier.height(20.dp))
            if (error != null) {
                Text(
                    error,
                    color = colors.danger,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.fillMaxWidth()
                        .background(colors.danger.copy(alpha = 0.08f), CardShape)
                        .border(1.dp, colors.danger.copy(alpha = 0.3f), CardShape)
                        .padding(14.dp)
                        .semantics { liveRegion = LiveRegionMode.Assertive },
                )
                Spacer(Modifier.height(16.dp))
            }
            if (notice != null) {
                Row(
                    Modifier.fillMaxWidth().background(colors.wash, CardShape).padding(14.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(painterResource(Res.drawable.ic_mail), null, tint = colors.green, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.size(10.dp))
                    Text(notice!!, color = colors.ink, style = MaterialTheme.typography.bodyMedium)
                }
                Spacer(Modifier.height(16.dp))
            }
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                OutlinedTextField(
                    value = email,
                    onValueChange = { email = it.take(254) },
                    label = { Text("Email address") },
                    placeholder = { Text("you@example.com") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        keyboardType = KeyboardType.Email,
                        imeAction = if (mode == Mode.SignIn) ImeAction.Next else ImeAction.Go,
                    ),
                    keyboardActions = KeyboardActions(onGo = { submit() }),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (mode == Mode.SignIn) {
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it.take(128) },
                        label = { Text("Password") },
                        placeholder = { Text("Your password") },
                        singleLine = true,
                        visualTransformation = if (showPassword) VisualTransformation.None else PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
                        keyboardActions = KeyboardActions(onGo = { submit() }),
                        trailingIcon = {
                            IconButton(onClick = { showPassword = !showPassword }) {
                                Icon(
                                    painterResource(if (showPassword) Res.drawable.ic_eye_off else Res.drawable.ic_eye),
                                    contentDescription = if (showPassword) "Hide password" else "Show password",
                                    tint = colors.muted,
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    TextButton(onClick = { changeMode(Mode.Forgot) }, modifier = Modifier.align(Alignment.End)) {
                        Text("Forgot your password?", color = colors.green)
                    }
                }
                Button(
                    onClick = { submit() },
                    enabled = canSubmit,
                    shape = CardShape,
                    colors = ButtonDefaults.buttonColors(containerColor = colors.green, contentColor = colors.surface),
                    modifier = Modifier.fillMaxWidth().height(52.dp),
                ) {
                    Text(
                        when {
                            busy -> "One moment…"
                            mode == Mode.SignIn -> "Sign in"
                            else -> "Send reset link"
                        },
                    )
                    Spacer(Modifier.size(8.dp))
                    Icon(painterResource(Res.drawable.ic_arrow_right), null, modifier = Modifier.size(18.dp))
                }
            }
            Spacer(Modifier.height(18.dp))
            if (mode == Mode.SignIn) {
                Text(
                    "Every account opens this same shared cookbook.",
                    color = colors.muted,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.align(Alignment.CenterHorizontally),
                )
            } else {
                TextButton(onClick = { changeMode(Mode.SignIn) }, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                    Text("Back to sign in", color = colors.green)
                }
            }
            // Signing in again from the sync banner: the cookbook is still open behind this screen.
            if (onCancel != null) {
                TextButton(onClick = onCancel, modifier = Modifier.align(Alignment.CenterHorizontally)) {
                    Text("Back to my cookbook", color = colors.green)
                }
            }
            Spacer(Modifier.height(12.dp))
            Row(Modifier.align(Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(Res.drawable.ic_lock_keyhole), null, tint = colors.muted, modifier = Modifier.size(13.dp))
                Spacer(Modifier.size(6.dp))
                Text("Sign in to open your shared cookbook.", color = colors.muted, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

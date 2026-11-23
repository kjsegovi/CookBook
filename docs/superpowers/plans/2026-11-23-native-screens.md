# Native Apps, Plan 2: App Shells and Screens — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Runnable Android and iOS apps on the Plan 1 shared core. One set of Compose Multiplatform screens gives full parity with the website: sign-in, home, library, recipe detail and editor, photos, import and drafts, meal plan (week and month), menus, pantry, shopping, settings, Paprika import, and the sync and conflict banners.

**Architecture:**
- A `composeApp` KMP module holds every screen and depends on `:shared`.
- `androidApp` (an Android application module) and `iosApp` (an Xcode project) are thin hosts. Each builds an `AppConfig` and an `AppContainer` and shows `App()`.
- Screens read `Cookbook.view/status/...` through one `CookbookViewModel` per screen family, and write through `Cookbook.save(type, payload)`. Command payloads are the same JSON the website sends, so the server and the Kotlin commands treat them identically.
- Task 1 makes something you can run (sign-in plus the recipe list on both platforms). Every later task adds screens to that running app.

**Tech Stack:** Kotlin 2.4 / Compose Multiplatform (latest stable compatible with Kotlin 2.4.21) / Navigation Compose for multiplatform / androidx.lifecycle ViewModel (multiplatform) / Coil 3 (multiplatform, with a custom fetcher) / FileKit (multiplatform file and photo pickers) / Compose resources for fonts and strings. Shared core: Plan 1 (`native/shared`).

**Spec:** `docs/superpowers/specs/2026-11-21-kmp-native-apps-design.md`. Plan 1: `docs/superpowers/plans/2026-11-21-native-shared-core.md`.

**Next plan (not this one):** Plan 3 covers:
- `cookbook://` deep links, the Android `ACTION_SEND` share target and the iOS share extension
- iOS Reminders sync (Shortcut handoff and return)
- the `native.yml` CI workflow
- staging data seeding and test accounts
- retiring Capacitor
- Android session-token encryption and backup exclusion
- release signing

## Global Constraints

- Minimum Android API 26, compileSdk 37. Minimum iOS 17. Application and bundle id `app.cookbook.mobile` (debug builds add the suffix `.debug` on Android).
- JDK: `JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"`. Android SDK at `~/Library/Android/sdk`. Xcode 27.2 is installed, with the iOS 27.2 simulator (iPhone 18 Pro). The Android emulator AVD is `Medium_Phone_API_37.0`.
- **Backends.** Debug builds use the staging project, release builds use production:

  | Build | `supabaseUrl` | `publishableKey` | `publicAppUrl` |
  |---|---|---|---|
  | Debug | `https://kffbnmocjxnmjikukpyd.supabase.co` | from `npx supabase projects api-keys --project-ref kffbnmocjxnmjikukpyd` (type `publishable`) | `https://kjsegovi.github.io/CookBook/` |
  | Release | `https://xnnomwmfjibtbgitnwcl.supabase.co` | `VITE_SUPABASE_PUBLISHABLE_KEY` from `.env.local` | `https://kjsegovi.github.io/CookBook/` |

  - Publishable keys are public by design and may be committed.
  - Never put a secret or service-role key in the apps.
  - Local runs against `tests/fixtures/preview-backend.mjs` use a third configuration, `local`: URL `http://10.0.2.2:54321` on the Android emulator, `http://127.0.0.1:54321` on the iOS simulator, key `local-preview`. It is selected with a Gradle property or an Xcode scheme, never by default.
- **Behaviour, copy and validation follow the website.**
  - The reference for a screen is its website component (named per task under "Reference").
  - When this plan and the website disagree on what a screen does or says, the website wins. Error text comes from `DomainError` messages, which already match the server.
  - Native-only improvements allowed by the spec: the cooking view keeps the screen awake; printing uses the platform print dialog.
- **Writes go through `Cookbook.save(type, payload)`** with the website's payload shape for that command. Read the payload builder in the reference component and copy its keys exactly, including `__expected` / `expectedUpdatedAt` guards. Screens never mutate `State` themselves.
- **Threading:** `Cookbook` runs on its own confined dispatcher (Plan 1). Screens call its suspend functions from `viewModelScope` and collect its `StateFlow`s. No screen does JSON or SQLite work on the main thread.
- **Design language:**
  - Colours (light theme):

    | Name | Hex |
    |---|---|
    | green | `#35664b` |
    | green-dark | `#284e3a` |
    | ink | `#24362d` |
    | muted | `#627067` |
    | paper | `#faf9f5` |
    | surface | `#ffffff` |
    | wash | `#e9efe6` |
    | line | `#e1e4dc` |
    | danger | `#a43831` |
    | amber | `#815816` |

  - Corner radius 14 dp on cards. Fonts: Lora (headings) and DM Sans (body).
  - Bottom tab bar: Home, Recipes, Plan, Pantry, Shop. Menus and Settings are reachable from the top bar.
  - Dark mode: derive a dark palette from the same hues (no dark mode exists on the website; my call).
- Package roots: `app.cookbook.app` (composeApp), `app.cookbook.android`, iOS Swift module `iosApp`.
- Library versions: the latest stable release of each, pinned in `native/gradle/libs.versions.toml`.

## Review Focus

1. **Offline at launch** (airplane mode, signed in earlier): the app must open to the saved cookbook, not the sign-in screen, and show the offline banner. Pinned in Task 2 (`opensOfflineToSavedCookbook` UI test).
2. **Editing while a refresh replaces the view underneath:** a form must not lose typed text or overwrite another device's newer version silently. The website's "This item changed… reopen" 409 path must show as an error on the form, and a recipe editor that sees a newer `updatedAt` must show "A newer version is available". Pinned in Task 5 (`editorShowsNewerVersionBanner`) and Task 9 (`pantryFormShowsConflict`).
3. **Photos with no connection:** a photo added offline must show at once from its local copy, upload with the next sync, and never block the recipe save. Pinned in Task 4 (`offlinePhotoShowsLocallyAndUploadsBeforeCommand`).
4. **Large libraries (2,000 recipes):** the library must scroll and search without janking. Search is debounced and runs off the main thread, and lists are lazy. Pinned in Task 3 (`searchOf2000RecipesStaysOffMainThread`).
5. **Rotation, backgrounding and process death on Android:** screen state (search text, filters, half-filled forms) survives rotation, and the app reopens to the same tab. Pinned in Task 2 (`stateSurvivesRecreation`).

---

## File Structure

```
native/
  settings.gradle.kts                      include(":shared", ":composeApp", ":androidApp")
  composeApp/build.gradle.kts              KMP library (android, iosArm64, iosSimulatorArm64), Compose MP
  composeApp/src/commonMain/kotlin/app/cookbook/app/
    App.kt                                  root composable: theme, navigation, banners
    AppConfig.kt                            AppConfig + AppContainer (builds Cookbook, PhotoRepository)
    theme/Theme.kt, theme/Type.kt           palette, fonts, shapes
    nav/Routes.kt, nav/AppNavHost.kt        type-safe routes, bottom bar
    ui/                                     shared widgets: Stars, Chips, SectionHead, Banner, ConfirmDialog, AmountField
    sync/SyncBanner.kt, sync/ProblemCard.kt
    auth/SignInScreen.kt, auth/AuthViewModel.kt
    home/HomeScreen.kt
    recipes/LibraryScreen.kt, LibraryViewModel.kt, RecipeSearch.kt
    recipes/RecipeDetailScreen.kt, CookDialog.kt, PlanEntryDialog.kt
    recipes/RecipeEditorScreen.kt, EditorViewModel.kt
    photos/PhotoRepository.kt, photos/CookbookPhoto.kt (Coil fetcher), photos/PreparePhoto.kt (expect)
    importing/ImportDialog.kt, importing/DraftsScreen.kt
    plan/WeekScreen.kt, plan/MonthScreen.kt, plan/PlanViewModel.kt
    menus/MenusScreen.kt, menus/MenuEditor.kt
    pantry/PantryScreen.kt, pantry/PantryForms.kt
    shopping/ShoppingScreen.kt, shopping/ShoppingForms.kt
    settings/SettingsScreen.kt, settings/PaprikaImport.kt, settings/Backup.kt
    platform/Platform.kt                    expect: keepScreenOn, printRecipe, shareFile, openUrl
  composeApp/src/{androidMain,iosMain}/kotlin/app/cookbook/app/platform/   actuals
  composeApp/src/commonMain/composeResources/font/   lora-*.ttf, dmsans-*.ttf (OFL)
  composeApp/src/commonTest/ …                       view-model and helper tests
  androidApp/build.gradle.kts, androidApp/src/main/AndroidManifest.xml, MainActivity.kt
  iosApp/iosApp.xcodeproj, iosApp/iosApp/{iOSApp.swift, ContentView.swift, Info.plist}, Config/{Debug,Release,Local}.xcconfig
  shared/src/commonMain/kotlin/app/cookbook/core/paprika/Paprika.kt  (Task 11: zip/gzip + mapping; inflate is expect/actual)
```

---

### Task 1: App shells that sign in and list recipes (plus Plan 1 carry-overs)

**Files:**
- Create: the `composeApp` module (`App.kt`, `AppConfig.kt`, `theme/*`, `auth/*`, `recipes/LibraryScreen.kt` as a minimal read-only list), the `androidApp` module, and the `iosApp` Xcode project with `Debug`, `Release` and `Local` xcconfigs.
- Modify: `native/settings.gradle.kts`, `native/gradle/libs.versions.toml`.
- Modify (Plan 1 carry-overs): `shared/.../Cookbook.kt` (KDoc and the outbox-read guard) and `shared/.../sync/SyncEngine.kt` (426 mapping).
- Test: `composeApp/src/commonTest/.../AuthViewModelTest.kt`, plus the shared tests listed below.

**Interfaces:**
- Produces: `data class AppConfig(val backend: BackendConfig, val build: String /* "debug"|"release"|"local" */)`.
- Produces: `class AppContainer(config: AppConfig, platform: PlatformServices)`, which exposes `val cookbook: Cookbook` and (from Task 4) `val photos: PhotoRepository`.
- Produces: `interface PlatformServices { val driverFactory: DriverFactory; val sessionStorage: SessionStorage; fun online(): Boolean; val onlineChanges: Flow<Boolean> }`, implemented by `androidApp` (ConnectivityManager callback) and by the iOS bridge in `iosMain` (`NWPathMonitor`).
- Produces: `@Composable fun App(container: AppContainer)`. Android calls it with `setContent`; iOS calls `MainViewController(container)` = `ComposeUIViewController { App(container) }`.
- Produces: `class AuthViewModel(cookbook: Cookbook) : ViewModel`, with `state: StateFlow<AuthState>` where `AuthState = Loading | SignedOut(error: String?) | Ready` and `fun signIn(email, password)`, `fun sendReset(email)`.
- `App` collects `onlineChanges` and calls `cookbook.connectivityChanged()`. It also calls `cookbook.refresh()` when the app returns to the foreground (lifecycle `ON_START`).

- [ ] **Step 1: Plan 1 carry-overs.** These are the deferred findings from the Plan 1 final review.
  - Cookbook KDoc: the caller's scope must use a `SupervisorJob`, and the `online()` callback may run on any thread.
  - `SyncEngine`: map an `IllegalArgumentException` to 426 only when it comes from decoding a server response, not from `beforeSend`. An IAE from `beforeSend` is a status-0 failure.
  - `Cookbook.open()`: if reading the outbox throws, keep the stored rows (persistence disabled for this session), open with an empty in-memory queue, and set `lastError` to "Some unsynced changes on this device could not be read."
  - Tests:
    - `beforeSendArgumentErrorIsRetriedNotUpdateApp` (SyncEngineTest)
    - `unreadableOutboxDoesNotOverwriteStoredRows` (CookbookJvmTest)
- [ ] **Step 2: Write `AuthViewModelTest`** against a fake `Session` and fake API (reuse the shared module's test fakes; expose them through a `testFixtures`-style source set or copy them into composeApp `commonTest`):
  - the initial state is `Loading` → `Ready` when `open()` finds a saved snapshot;
  - with no saved snapshot and no session, the state becomes `SignedOut(null)`;
  - a wrong password gives `SignedOut("That email and password didn’t match. Please try again.")`, the website's text from `src/app.tsx`;
  - `sendReset` passes `publicAppUrl + "?auth=recovery"` as the redirect (the same as the website's `resetPasswordForEmail`).
- [ ] **Step 3:** Run `./gradlew :composeApp:jvmTest` (add a jvm target to composeApp for fast view-model tests) or `:composeApp:testAndroidHostTest`. Expected: FAIL.
- [ ] **Step 4: Implement** the files above.
  - **Sign-in screen:** matches `src/app.tsx` `Login` (email, password with show/hide, forgot password, the copy "Welcome to your kitchen.").
  - **Library:** a lazy list of recipe titles with photo placeholders, read from `cookbook.view`.
  - **Fonts:** download TTF files of Lora (400, 600) and DM Sans (400, 500, 700) from the official google/fonts GitHub repository (OFL). Commit them with their license files.
- [ ] **Step 5:** Run the tests. Expected: PASS.
- [ ] **Step 6: Run it.**
  - Start `node tests/fixtures/preview-backend.mjs` and build with the `local` configuration.
  - Android: `./gradlew :androidApp:installDebug -Pcookbook.backend=local`, then launch on the emulator.
  - iOS: build the `Local` scheme with `xcodebuild` and launch on the iPhone 18 Pro simulator.
  - Sign in as `qa@example.test` / `local-qa-password` on both. Expected: 54 recipe titles listed on both platforms. Take a screenshot of each.
- [ ] **Step 7:** Commit: `git commit -m "native: Android and iOS app shells with sign-in and recipe list"`.

### Task 2: App frame, navigation, sync and conflict banners

**Files:**
- Create: `nav/Routes.kt`, `nav/AppNavHost.kt`, `sync/SyncBanner.kt`, `sync/ProblemCard.kt`, `ui/*` (Stars, Chips, SectionHead, Banner, ConfirmDialog).
- Test: `commonTest/.../SyncBannerStateTest.kt`; UI tests `composeApp/src/androidInstrumentedTest/.../FrameTest.kt` (Compose UI test, run on the emulator).

**Reference:** `src/components/kitchen.tsx`, specifically the `Kitchen` frame: the header, mobile nav, notice and alert area, and `SyncProblem`. Also `src/lib/sync-engine.ts`: `keepMine`, `copyOfMine` and `describeProblem`, already ported as `sync/Problems.kt`.

**Interfaces:**
- Produces: `sealed interface Route` with these routes:
  - `Home`, `Recipes(category: String? = null, status: String? = null)`, `Recipe(id)`, `EditRecipe(id: String?)` (`null` = new), `Draft(id)`
  - `Plan`, `Menus`, `Pantry`, `Shopping`, `Settings`
- Produces: `@Composable fun SyncBanner(status: SyncStatus, lastError: String?, needsSignIn: Boolean, onSignIn: () -> Unit)`. Its texts are the website's:
  - "Offline. N change(s) is/are saved on this device and will sync when you’re back online."
  - "Syncing N change(s)…"
  - and the `lastError`.
- Produces: `@Composable fun ProblemCard(problem: Problem, state: State, onKeepMine, onCopy, onDismiss)`. The buttons are **Keep mine** (409 only), **Save mine as a copy** (when `copyOfMine` is non-null), and **Keep theirs** (409) or **Discard** (otherwise). Each calls `cookbook.retry` or `cookbook.dismiss`.

- [ ] **Step 1: Write the tests.**
  - `SyncBannerStateTest`: the message for each `status` combination matches the website strings.
  - `FrameTest`:
    - `bottomBarNavigatesBetweenTabs`
    - `opensOfflineToSavedCookbook`: with a saved snapshot in the store, `online = false` and no session, the app shows the Home tab and the offline banner, not the sign-in screen.
    - `stateSurvivesRecreation`: rotate with search text typed on Recipes, and the text and tab persist.
    - `problemCardKeepMineRetries`
- [ ] **Step 2:** Run `./gradlew :composeApp:connectedAndroidDeviceTest` (or the current AGP KMP instrumented-test task) on the running emulator. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - The tab bar uses Material 3 `NavigationBar` with the design palette.
  - The top bar shows Menus and Settings and a refresh action, which calls `cookbook.refresh()`.
  - Banners stack above the content.
  - Problems are listed first, as on the website.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: app frame, navigation and sync banners"`.

### Task 3: Library

**Files:**
- Create: `recipes/LibraryViewModel.kt`, `recipes/RecipeSearch.kt`, full `recipes/LibraryScreen.kt`.
- Test: `commonTest/.../RecipeSearchTest.kt`, `LibraryViewModelTest.kt`.

**Reference:** `src/components/kitchen.tsx` `Library` (filters, sort, 24-at-a-time paging, the drafts list, nested categories: `recipeCategories`, `inCategory`, `allCategories`, `categoryLabel`), `src/lib/recipe-index.ts` (`recipeSearchText`, cached availability), and `RecipeCard`.

**Interfaces:**
- Produces: `fun recipeSearchText(r: Recipe): String`, a port of `recipe-index.ts`.
- Produces: `data class LibraryFilters(query, category, collection /* ""|"try"|"favorites"|"cooked" */, tags: String, maxTime: Int?, pantryReady: Boolean, minRating: Int, sort /* "recent"|"title"|"rating"|"time" */)`.
- Produces: `fun filterRecipes(state: State, f: LibraryFilters): List<Recipe>`, pure and testable.
- Produces: `class LibraryViewModel(cookbook) : ViewModel`, with `filters: MutableStateFlow` (saved in `SavedStateHandle`), `results: StateFlow<List<Recipe>>` (computed on `Dispatchers.Default`, with a 200 ms debounce on the query) and `fun favorite(recipe)` → `save("recipe.favorite", {id, favorite: !favorite})`.

- [ ] **Step 1: Write the tests.**
  - `RecipeSearchTest`: titles, ingredient names and tags are all searchable; nested category `"Dinner"` matches `"Dinner / Pasta"`; `minRating`; the `cooked` collection uses `batches`; `pantryReady` uses `availability(state, r, settings.servings)`. Each sort order is checked against the website's comparator.
  - `searchOf2000RecipesStaysOffMainThread`: a 2,000-recipe state; the filter runs on a non-main dispatcher and finishes in under 200 ms on the JVM.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - Lazy grid (2 columns on phones, adaptive on tablets) of recipe cards: photo, title, category, time, servings, heart, and stars when rated.
  - The filters sheet and sort menu.
  - A drafts list ("Waiting for review") at the top, as on the website.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: recipe library with search, filters and sorting"`.

### Task 4: Photos

**Files:**
- Create: `photos/PhotoRepository.kt`, `photos/CookbookPhoto.kt`, and `photos/PreparePhoto.kt` (`expect fun preparePhoto(bytes: ByteArray, mime: String): PreparedPhoto`), with actuals in androidMain (`Bitmap` → WebP lossy at quality 84, plus a 480 px thumbnail at 76) and iosMain (`UIImage` → JPEG 0.84 / 0.76, because iOS has no WebP encoder).
- Modify: `shared/.../Cookbook.kt` adds `suspend fun addPhoto(bytes: ByteArray, mime: String): String` (returns a `photo:` reference) and wires `beforeSend` to upload pending photos.
- Test: `commonTest/.../PhotoRepositoryTest.kt`, shared `CookbookTest` additions.

**Reference:** `src/lib/api.ts` (`uploadPhoto`, `uploadPendingPhotos`, `photoSource`), `src/lib/photo-cache.ts`, `src/lib/photo-resolver.ts`, `src/lib/prepare-photo.ts` (1600 px long edge, 480 px thumbnail).

**Interfaces:**
- Produces: `data class PreparedPhoto(val photo: ByteArray, val photoMime: String, val thumbnail: ByteArray?)`.
- Produces: `class PhotoRepository(cookbook, api, cacheDir: okio.Path or platform path, scope)`. It has `suspend fun image(reference: String, variant: String /* "thumbnail"|"full" */): ByteArray?`, which serves from the disk cache, otherwise does a batched `photoUrls` call (up to 24 references), then downloads and caches. Remote `https` images are fetched directly.
- Produces: `Cookbook.addPhoto` chooses the id up front (`Ids.uuid()`). The reference is `photo:<householdId>/<id>.<ext>` (ext `webp`/`jpg`/`png` from the prepared mime). It stores the bytes in the photo cache under both variants, then:
  - when online, calls `api.uploadPhoto(id, …)`, falling back to the queue on status 0;
  - otherwise, writes the files and `store.addPendingUpload`.
  - `beforeSend` uploads every pending upload in order and removes each one after success.
- Produces: a Coil 3 `Fetcher.Factory` for `photo:` references backed by `PhotoRepository`, so `AsyncImage(model = recipe.image)` works for both `photo:` and `https` images.

- [ ] **Step 1: Write the tests.**
  - `offlinePhotoShowsLocallyAndUploadsBeforeCommand`: `addPhoto` while offline, then `image()` returns the local bytes; back online, a `recipe.save` that uses the reference triggers the upload first (call order recorded by the fake API).
  - `photoUrlsAreBatchedBy24`
  - `missingThumbnailFallsBackToFull`
  - `signOutClearsPendingUploadsOnlyWithForce`: pending uploads now count as unsynced, fixing the Plan 1 minor.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS. Then run the shared module's `allTests`. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: photo display cache, offline photo uploads and Coil integration"`.

### Task 5: Recipe detail and editor

**Files:**
- Create: `recipes/RecipeDetailScreen.kt`, `recipes/CookDialog.kt`, `recipes/PlanEntryDialog.kt`, `recipes/RecipeEditorScreen.kt`, `recipes/EditorViewModel.kt`, `platform/Platform.kt` (+ actuals: `keepScreenOn(Boolean)`, `printRecipe(html: String)`).
- Test: `commonTest/.../EditorViewModelTest.kt`, `RecipeDetailLogicTest.kt`; UI test `RecipeFlowTest.kt`.

**Reference:**
- `src/components/kitchen.tsx`: `RecipeDetail` (stars → `recipe.rate`, category chips, photo strip, servings scaling via `formatAmount(amount * servings / recipe.servings, unit)`, cooking view, crossing off, pantry status via `availability`, nutrition, related, cooking history, favourite, delete with confirmation), `CookForm` (usage review, the `expected` snapshot per pantry line, leftovers location) and `PlanForm`.
- `src/components/recipe-editor.tsx`: all fields, primary-first `images`/`categories` handling, paste-parse with `parseIngredient`, the related picker, nutrition, the "A newer version is available" banner, and the save payload with `expectedUpdatedAt`.

**Interfaces:**
- Produces: `class EditorViewModel(cookbook, recipeId: String?, draftId: String?) : ViewModel`, which holds a mutable `Recipe` copy (saved through `SavedStateHandle` as JSON).
  - `newerVersionAvailable: StateFlow<Boolean>`: true when the stored `updatedAt` differs from the one the editor opened with.
  - `fun save()` → `recipe.save` with `expectedUpdatedAt` set only when the recipe already exists.
  - `fun saveDraft()` → `draft.save` with the website's payload.
- Produces: `expect object Platform { fun keepScreenOn(on: Boolean); fun printRecipe(title: String, html: String); fun shareFile(name: String, bytes: ByteArray, mime: String); fun openUrl(url: String) }`. `shareFile` opens the system share sheet (Android `ACTION_SEND` through a `FileProvider`; iOS `UIActivityViewController`). Task 11 uses it for backup export. `openUrl` opens source links in the browser. Android uses `WindowManager` `FLAG_KEEP_SCREEN_ON` and `PrintManager` with a WebView; iOS uses `UIApplication.isIdleTimerDisabled` and `UIPrintInteractionController` with `UIMarkupTextPrintFormatter`.

- [ ] **Step 1: Write the tests.**
  - `EditorViewModelTest`:
    - `savesWithExpectedUpdatedAtOnlyForExistingRecipes`
    - `editorShowsNewerVersionBanner`: the view updates under the editor with a newer `updatedAt`.
    - `pasteParsesIngredients`
    - `changingPrimaryPhotoMovesItFirst`
    - `errorsFromSaveShowOnForm`: a DomainError message is exposed.
  - `RecipeDetailLogicTest`: `scaledAmount` matches the website for 1/3, 2.5×, and null amounts; the cook payload builds `usage` with the `expected` JSON of each pantry item.
  - `RecipeFlowTest` (UI): open a recipe, rate 4 stars, open the editor, change the title, save, and the detail shows the new title.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. The editor uses FileKit's image picker (library or camera) → `Cookbook.addPhoto`.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: recipe detail, cooking view and editor"`.

### Task 6: Import and drafts

**Files:**
- Create: `importing/ImportDialog.kt`, `importing/DraftsScreen.kt`. The draft review reuses `RecipeEditorScreen` in draft mode.
- Test: `commonTest/.../ImportViewModelTest.kt`.

**Reference:** `src/components/kitchen.tsx` (`ImportForm`, `importUrl`, the offline draft and its warning text) and `src/components/recipe-editor.tsx` draft mode (import review, source text, "Keep as draft", "Save to recipe library").

**Interfaces:**
- Consumes: `Cookbook.importLink(url): String`, which returns a draft id and creates an offline draft when there is no connection.
- Produces: `class ImportViewModel(cookbook)`, with `fun import(url)` → navigates to `Route.Draft(id)`, and `busy`/`error` state. "Start a draft from text" saves `draft.save` with `blankRecipe(Ids.uuid(), now)`, as the website does.

- [ ] **Step 1: Write the tests.** `importOnlineNavigatesToDraft`, `importOfflineSavesDraftWithWarning` (the website's warning text), `startFromTextCreatesBlankDraft`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: link import and draft review"`.

### Task 7: Meal plan, week and month

**Files:**
- Create: `plan/PlanViewModel.kt`, `plan/WeekScreen.kt`, `plan/MonthScreen.kt`. Reuse `recipes/PlanEntryDialog.kt` and `recipes/CookDialog.kt`.
- Test: `commonTest/.../PlanLayoutTest.kt`; UI test `MonthMoveTest.kt`.

**Reference:**
- `src/components/kitchen.tsx`: the week grid, `PlanCard`, `PlanForm`, cook and eat leftovers, `startWeek`/`addDays`/`weekEnd`, and `settings.weekStartsOn`.
- `src/components/plan-month.tsx`: the 42-day grid, drag and tap-to-move → `plan.move`, done entries not movable, the leftover style, and the status line text.

**Interfaces:**
- Produces: `fun monthDays(month: YearMonth, weekStartsOn: Int): List<String>` (42 ISO dates) and `fun startWeek(date: String, weekStartsOn: Int): String`, pure ports.
- Produces: `class PlanViewModel(cookbook)`, which keeps the view mode (`week`/`month`, saved) and exposes `move(id, date)`, `delete(id)`, `cook(entry, payload)` and `eat(entry)`.

- [ ] **Step 1: Write the tests.** `PlanLayoutTest`: `monthDays` for November 2026 starting Monday vs Sunday matches the website's `start` calculation; `startWeek`. `MonthMoveTest` (UI): tap a meal, tap the next day, and the meal moves (`plan.move` saved); a leftover before its cooking day shows the DomainError text.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Drag uses `detectDragGesturesAfterLongPress` with drop-target hit testing. Tap-to-move works everywhere.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: meal plan week and month views"`.

### Task 8: Menus

**Files:**
- Create: `menus/MenusScreen.kt`, `menus/MenuEditor.kt`.
- Test: `commonTest/.../MenuEditorTest.kt`.

**Reference:** `src/components/menus.tsx` (list, day grouping, editor rows of recipe + day 1–31 + slot, "Add to meal plan" with a date for day 1, delete confirmation text).

- [ ] **Step 1: Write the tests.** `savesMenuWithExpectedUpdatedAt`, `emptyRowsAreDropped`, `planMenuSendsDate`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: menus"`.

### Task 9: Pantry

**Files:**
- Create: `pantry/PantryScreen.kt`, `pantry/PantryForms.kt` (item form, aliases form, stock-change log).
- Test: `commonTest/.../PantryFormsTest.kt`.

**Reference:** `src/components/kitchen.tsx`: `Pantry`, `PantryForm` (amount parsing with `fraction`, the invalid-amount message, locations Pantry/Fridge/Freezer, `__expected`), `AliasForm`, and the movements list.

- [ ] **Step 1: Write the tests.**
  - `pantryFormSendsExpectedSnapshot`
  - `invalidAmountShowsWebsiteMessage`: "Use a number or fraction, such as 1/2. Leave blank for on hand."
  - `pantryFormShowsConflict`: a 409 DomainError from `save` is shown on the form.
  - `aliasFormSendsCommaList`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: pantry"`.

### Task 10: Shopping

**Files:**
- Create: `shopping/ShoppingScreen.kt`, `shopping/ShoppingForms.kt` (item form with the aisle suggestions `DEFAULT_AISLES`, purchase review).
- Test: `commonTest/.../ShoppingTest.kt`.

**Reference:** `src/components/kitchen.tsx`: `Shopping` (week picker, "Update from plan" → `shopping.generate`, groups sorted by `aisleOrder(settings.aisles)`, show-checked toggle, toggles → `shopping.toggle`, manual items and overrides → `shopping.save`, delete), and `PurchaseForm` → `shopping.purchase`. Reminders sync is Plan 3; show nothing for it yet.

- [ ] **Step 1: Write the tests.** `groupsFollowAisleOrder`, `toggleSavesFastPathCommand`, `purchaseSendsCheckedItemsWithLocations`, `generateUsesSelectedWeek`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: shopping list"`.

### Task 11: Settings, backup and Paprika import

**Files:**
- Create: `settings/SettingsScreen.kt`, `settings/Backup.kt` (export through the share sheet, restore through the file picker), `settings/PaprikaImport.kt`.
- Create: `shared/.../paprika/Paprika.kt`, a port of `src/lib/paprika.ts`: `unzip`, `readPaprikaExport`, `minutes`, `nutritionFrom`, `toRecipe`. Inflate is `expect fun inflate(data: ByteArray, gzip: Boolean): ByteArray`, with actuals `java.util.zip.Inflater`/`GZIPInputStream` (JVM/Android) and `platform.zlib` (iOS).
- Test: `shared/src/commonTest/.../PaprikaTest.kt` (port every case of `tests/paprika.test.mjs`, building the archive with the same layout), and `composeApp commonTest .../SettingsTest.kt`.

**Reference:**
- `src/components/kitchen.tsx` `SettingsPage` (servings, week start, auto-leftovers, categories, aisles, `__expected`, the "changed in another session" banner) and `SaveFromAnywhere` (omit the bookmarklet on native).
- `src/components/household-settings.tsx` (export, restore into an empty cookbook only, sign out with the unsynced-changes confirmation text).
- `src/components/paprika-import.tsx` (keep/replace choice, progress text, upload photos then `recipes.import` in chunks of 25).

**Interfaces:**
- Produces: `fun readPaprikaExport(bytes: ByteArray): List<PaprikaRecipe>` and `fun toRecipe(item: PaprikaRecipe, images: List<String>): JsonObject`, with the same output as the TypeScript `toRecipe`.
- `Backup`: `export` uses `api.export()` → a JSON file named `cookbook-household.json` → `Platform.shareFile`. `restore` uses the file picker → `api.restore`, refused client-side over 20 MB with the website's message.

- [ ] **Step 1: Write the tests.**
  - `PaprikaTest`: the same assertions as `tests/paprika.test.mjs` (servings "4 bowls" → 4, `1 hr 5 mins` → 65, groups from lines ending in ":", nutrition text, `on_favorites`, a non-zip input → "This is not a Paprika export. Choose a .paprikarecipes file.").
  - `SettingsTest`: `settingsSaveSendsExpectedAndAisles`; `signOutAsksWhenUnsynced` (the website's confirmation text with singular and plural).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run (shared and composeApp tests on JVM and iOS). Expected: PASS.
- [ ] **Step 5:** Commit: `git commit -m "native: settings, backup and Paprika import"`.

### Task 12: Home, end-to-end check on both platforms

**Files:**
- Create: `home/HomeScreen.kt`.
- Test: UI test `HomeTest.kt`, and a manual verification script `native/docs/manual-check.md`, a checklist used in Step 4.

**Reference:** `src/components/kitchen.tsx` home section (recently added, the drafts banner "N recipe(s) is/are waiting for review", category links, this week's meals, leftovers, "Good for another meal").

- [ ] **Step 1: Write `HomeTest`.** Recently added is ordered by `createdAt` descending (first 4). Tapping a category opens `Recipes(category=…)`. Leftovers show batches with `remaining > 0`.
- [ ] **Step 2:** Run. Expected: FAIL. Then implement. Then run. Expected: PASS.
- [ ] **Step 3:** Run all tests: `./gradlew :shared:allTests :composeApp:allTests` and the Android instrumented tests on the emulator. Expected: all PASS.
- [ ] **Step 4: Manual check on both platforms against the staging project** (debug builds), using a staging test account (Plan 3 seeds it; until then the account the owner creates). Walk through the checklist on the emulator and the simulator, with a screenshot of each screen:
  - sign in
  - library search and filter
  - recipe detail, rate, cooking view (screen stays on)
  - edit and save with a new photo
  - import a link
  - plan a meal, move it in the month view, cook it
  - create a menu and add it to the plan
  - pantry edit
  - generate shopping, check items off, purchase
  - settings save
  - Paprika import of `tests` fixture data
  - airplane mode: edit, then reconnect, and it syncs
  - the same recipe edited on the website and on the phone offline gives a conflict card
- [ ] **Step 5:** Commit: `git commit -m "native: home screen and full manual check"`.

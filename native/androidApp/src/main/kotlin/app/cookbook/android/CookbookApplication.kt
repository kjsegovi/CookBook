package app.cookbook.android

import android.app.Application
import app.cookbook.app.AppConfig
import app.cookbook.app.AppContainer
import app.cookbook.core.api.BackendConfig

/** Owns the one [AppContainer] for the process, so the cookbook outlives activity recreation. */
class CookbookApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        val backend = BackendConfig(BuildConfig.SUPABASE_URL, BuildConfig.PUBLISHABLE_KEY, BuildConfig.PUBLIC_APP_URL)
        container = AppContainer(AppConfig(backend, BuildConfig.BUILD_NAME), AndroidPlatformServices(this))
    }
}

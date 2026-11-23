package app.cookbook.app.platform

import io.ktor.client.HttpClient

/** The platform's HTTP engine: OkHttp on Android, Darwin (NSURLSession) on iOS. */
internal expect fun platformHttpClient(): HttpClient

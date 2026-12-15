package app.cookbook.app.ui

import kotlinx.datetime.LocalDate
import kotlinx.datetime.TimeZone
import kotlinx.datetime.toLocalDateTime
import kotlin.time.Clock
import kotlin.time.Instant

// Dates as the website shows and sends them (src/components/kitchen.tsx).

/** The website's `today()`: the kitchen's date, in America/Phoenix, as `YYYY-MM-DD`. */
fun today(now: Instant = Clock.System.now()): String = now.toLocalDateTime(KITCHEN_ZONE).date.toString()

private val KITCHEN_ZONE = TimeZone.of("America/Phoenix")

private val MONTHS = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
private val WEEKDAYS = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")

/** The website's `shortDate`: "Nov 23", or "Mon, Nov 23" with [weekday]; [date] is `YYYY-MM-DD`. */
fun shortDate(date: String, weekday: Boolean = false): String {
    val d = LocalDate.parse(date)
    val text = MONTHS[d.month.ordinal] + " " + d.day
    return if (weekday) WEEKDAYS[d.dayOfWeek.ordinal] + ", " + text else text
}

/** The short weekday of [date] (`YYYY-MM-DD`), as the website's `{ weekday: 'short' }`: "Mon". */
fun weekdayShort(date: String): String = WEEKDAYS[LocalDate.parse(date).dayOfWeek.ordinal]

/** `new Date().toISOString()`: UTC with milliseconds, for new records' `createdAt` and `updatedAt`. */
fun isoNow(now: Instant = Clock.System.now()): String {
    val t = Instant.fromEpochMilliseconds(now.toEpochMilliseconds()).toLocalDateTime(TimeZone.UTC)
    fun two(n: Int) = n.toString().padStart(2, '0')
    return "${t.year.toString().padStart(4, '0')}-${two(t.month.ordinal + 1)}-${two(t.day)}T${two(t.hour)}:${two(t.minute)}:${two(t.second)}." +
        (t.nanosecond / 1_000_000).toString().padStart(3, '0') + "Z"
}

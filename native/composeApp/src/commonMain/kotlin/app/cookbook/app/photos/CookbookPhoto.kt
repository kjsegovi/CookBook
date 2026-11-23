package app.cookbook.app.photos

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import app.cookbook.app.resources.Res
import app.cookbook.app.resources.ic_utensils
import app.cookbook.app.theme.CookbookTheme
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.Uri
import coil3.compose.AsyncImage
import coil3.decode.DataSource
import coil3.decode.ImageSource
import coil3.fetch.FetchResult
import coil3.fetch.Fetcher
import coil3.fetch.SourceFetchResult
import coil3.key.Keyer
import coil3.request.Options
import okio.Buffer
import org.jetbrains.compose.resources.painterResource

/** A recipe photo to show: a `photo:` reference or a web address, in "thumbnail" or "full" size. */
data class CookbookPhoto(val reference: String, val variant: String = "thumbnail")

/**
 * Loads [CookbookPhoto]s, and plain `photo:` and http(s) strings (full size), through [PhotoRepository], so
 * `AsyncImage(model = recipe.image)` works for both private and web images and shows them offline.
 */
class CookbookPhotoFetcher(
    private val photos: PhotoRepository,
    private val photo: CookbookPhoto,
    private val options: Options,
) : Fetcher {
    override suspend fun fetch(): FetchResult {
        val bytes = photos.image(photo.reference, photo.variant) ?: throw PhotoUnavailable(photo.reference)
        return SourceFetchResult(
            source = ImageSource(Buffer().write(bytes), options.fileSystem),
            mimeType = null,
            dataSource = DataSource.DISK,
        )
    }

    class Factory(private val photos: PhotoRepository) : Fetcher.Factory<CookbookPhoto> {
        override fun create(data: CookbookPhoto, options: Options, imageLoader: ImageLoader): Fetcher =
            CookbookPhotoFetcher(photos, data, options)
    }

    /** Plain strings reach the fetchers as URIs. */
    class UriFactory(private val photos: PhotoRepository) : Fetcher.Factory<Uri> {
        override fun create(data: Uri, options: Options, imageLoader: ImageLoader): Fetcher? =
            if (data.scheme in SCHEMES) CookbookPhotoFetcher(photos, CookbookPhoto(data.toString(), "full"), options) else null
    }

    private companion object {
        val SCHEMES = setOf("photo", "https", "http")
    }
}

/** The photo couldn't be loaded now (no connection, or no such photo). */
class PhotoUnavailable(reference: String) : Exception("Your photo could not be loaded: $reference")

/** Each photo and size is its own entry in the memory cache. */
object CookbookPhotoKeyer : Keyer<CookbookPhoto> {
    override fun key(data: CookbookPhoto, options: Options): String = data.variant + ":" + data.reference
}

/** The image loader for recipe photos. */
fun photoImageLoader(context: PlatformContext, photos: PhotoRepository): ImageLoader =
    ImageLoader.Builder(context)
        .components {
            add(CookbookPhotoKeyer)
            add(CookbookPhotoFetcher.Factory(photos))
            add(CookbookPhotoFetcher.UriFactory(photos))
        }
        .build()

/** The photo image loader for this screen tree; none (placeholders only) in tests without photos. */
val LocalPhotoLoader = staticCompositionLocalOf<ImageLoader?> { null }

/**
 * A recipe photo filling [modifier]'s box, cropped to fit, as the website's `Photo` component: a placeholder saying
 * "Loading photo…" until it shows, or "No photo yet" when there is none or it can't be loaded.
 */
@Composable
fun RecipePhoto(reference: String, description: String, modifier: Modifier = Modifier, variant: String = "thumbnail") {
    val colors = CookbookTheme.colors
    val loader = LocalPhotoLoader.current
    var shown by remember(reference, variant) { mutableStateOf(false) }
    var failed by remember(reference, variant) { mutableStateOf(false) }
    Box(modifier.background(colors.wash), contentAlignment = Alignment.Center) {
        if (!shown) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(painterResource(Res.drawable.ic_utensils), null, tint = colors.muted, modifier = Modifier.size(24.dp))
                Text(
                    if (reference.isNotEmpty() && loader != null && !failed) "Loading photo…" else "No photo yet",
                    style = MaterialTheme.typography.labelMedium, color = colors.muted,
                )
            }
        }
        if (reference.isNotEmpty() && loader != null && !failed) {
            AsyncImage(
                model = CookbookPhoto(reference, variant),
                contentDescription = description,
                imageLoader = loader,
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
                onSuccess = { shown = true },
                onError = { failed = true },
            )
        }
    }
}

package dk.nota.flutterreadium

import android.webkit.JavascriptInterface
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.readium.r2.shared.publication.Publication
import java.net.URI

private const val TAG = "EpubImageTapBridge"

/**
 * JavaScript interface injected into each EPUB resource WebView via
 * [org.readium.r2.navigator.epub.EpubNavigatorFragment.Configuration.registerJavascriptInterface].
 *
 * Provides image previews, package navigation and note text for the current EPUB.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class EpubImageTapBridge {
    @JavascriptInterface
    fun onBookLink(href: String, source: String) {
        if (href.length > 8192) return
        val reader = ReadiumReader.currentReaderWidget ?: return
        ReadiumReader.launch {
            if (reader !== ReadiumReader.currentReaderWidget ||
                !ReadiumReader.appIsBookLinkSource(source)) return@launch
            reader.channel.onBookLinkActivated(href)
        }
    }

    @JavascriptInterface
    fun onBookNote(html: String, source: String) {
        if (html.length > 96_000) return
        val reader = ReadiumReader.currentReaderWidget ?: return
        ReadiumReader.launch {
            if (reader === ReadiumReader.currentReaderWidget &&
                ReadiumReader.appIsBookLinkSource(source)) reader.channel.onFootnote(html)
        }
    }

    @JavascriptInterface
    fun onImageTapped(json: String) {
        val publication =
            ReadiumReader.currentPublication ?: run {
                PluginLog.w(TAG, "::onImageTapped. No publication available.")
                return
            }
        val channel =
            ReadiumReader.currentReaderWidget?.channel ?: run {
                PluginLog.w(TAG, "::onImageTapped. No reader channel available.")
                return
            }
        try {
            val data = JSONObject(json)
            if (publication.suppressesImageTapEvents(data)) {
                PluginLog.d(TAG, "::onImageTapped. Suppressed for publication/content type.")
                return
            }
            val srcUrl = data.optString("srcUrl")
            val href =
                resolvePublicationHref(srcUrl) ?: run {
                    PluginLog.w(TAG, "::onImageTapped. Could not resolve href for srcUrl=$srcUrl")
                    return
                }

            val result =
                JSONObject().apply {
                    put("href", href)
                    val alt = data.optString("alt").ifEmpty { null }
                    if (alt != null) put("alt", alt)
                    val rectData = data.optJSONObject("rect")
                    if (rectData != null) put("rect", rectData)
                    val nw = data.optInt("nw").takeIf { it > 0 }
                    val nh = data.optInt("nh").takeIf { it > 0 }
                    if (nw != null) put("pixelWidth", nw)
                    if (nh != null) put("pixelHeight", nh)
                }

            PluginLog.d(TAG, "::onImageTapped href=$href")
            channel.onImageTapped(result.toString())
        } catch (e: Exception) {
            PluginLog.w(TAG, "::onImageTapped. Failed to process event: $e")
        }
    }

    private fun resolvePublicationHref(srcUrl: String): String? {
        if (srcUrl.isEmpty()) return null
        if (srcUrl.startsWith("data:image/")) return srcUrl
        val publication = ReadiumReader.currentPublication ?: return null
        return try {
            val imgPath = URI(srcUrl).path
            val allLinks = publication.readingOrder + publication.resources
            allLinks
                .find { link ->
                    val linkHref = URI(link.href.toString()).path?.trimStart('/') ?: return@find false
                    imgPath.endsWith("/$linkHref") || imgPath == linkHref
                }?.href
                ?.toString()
                ?: imgPath.trimStart('/')
        } catch (e: Exception) {
            PluginLog.w(TAG, "::resolvePublicationHref. URI parse failed for srcUrl=$srcUrl: $e")
            null
        }
    }

    private fun Publication.suppressesImageTapEvents(data: JSONObject) =
        conformsTo(Publication.Profile.DIVINA) || data.optBoolean("notaComicPageImage", false)
}

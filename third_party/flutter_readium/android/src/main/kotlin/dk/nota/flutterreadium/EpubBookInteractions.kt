package dk.nota.flutterreadium

internal const val EPUB_BOOK_NOTE_CSS =
    """[*|type~="footnote"],[*|type~="endnote"],[*|type~="rearnote"],[epub\:type~="footnote"],[epub\:type~="endnote"],[epub\:type~="rearnote"],
       [role~="doc-footnote"],[role~="doc-endnote"],[data-wenku-book-note]{display:none!important}"""

/**
 * Captures authored hyperlinks before the generic image and tap-zone handlers.
 * Only the Readium package origin is allowed through the internal link bridge.
 */
internal val EPUB_BOOK_INTERACTIONS = """
    (function () {
        if (window.__wenkuBookLinks || !document.body || typeof FlutterImageBridge === 'undefined') return;
        window.__wenkuBookLinks = true;
        var source = location.href;
        var latestLink = 0;
        var xhtml = 'http://www.w3.org/1999/xhtml';
        var style = document.createElementNS(xhtml, 'style');
        style.textContent = ${org.json.JSONObject.quote(EPUB_BOOK_NOTE_CSS)};
        (document.head || document.documentElement).appendChild(style);

        function tokens(node, attr) {
            return (node.getAttribute(attr) || '').toLowerCase().trim().split(/\s+/);
        }
        function noteReference(anchor) {
            return tokens(anchor, 'epub:type').includes('noteref') ||
                tokens(anchor, 'role').includes('doc-noteref') ||
                tokens(anchor, 'rel').includes('footnote') ||
                anchor.classList.contains('duokan-footnote');
        }
        function noteElement(node) {
            return tokens(node, 'epub:type').some(function (type) {
                return ['footnote', 'endnote', 'rearnote'].includes(type);
            }) || tokens(node, 'role').some(function (role) {
                return role === 'doc-footnote' || role === 'doc-endnote';
            });
        }
        function address(anchor) {
            var value = anchor.getAttribute('href') || anchor.getAttribute('xlink:href');
            if (!value || !value.trim() || value.trim() === '#') return null;
            try { return new URL(value, document.baseURI); } catch (_) { return null; }
        }
        function packageLink(url) {
            return url.protocol === 'https:' && url.hostname === 'readium_package' &&
                !url.username && !url.password && !url.port;
        }
        function sameResource(url) {
            return url.origin === location.origin && url.pathname === location.pathname;
        }
        function targetIn(doc, hash) {
            if (!hash) return null;
            try {
                var id = decodeURIComponent(hash.slice(1));
                var node = doc.getElementById(id);
                if (node) return node;
                return Array.from(doc.getElementsByName(id)).find(function (node) {
                    return node.localName === 'a';
                }) || null;
            } catch (_) { return null; }
        }
        function noteText(target) {
            var copy = target.cloneNode(true);
            copy.querySelectorAll('script,style,a[href]').forEach(function (child) {
                if (child.localName !== 'a' ||
                    tokens(child, 'role').includes('doc-backlink') ||
                    tokens(child, 'epub:type').includes('backlink') ||
                    /^[↩↵↑^返回]+$/.test(child.textContent.trim())) child.remove();
            });
            return copy.textContent.trim();
        }
        function showNoteText(text) {
            text = (text || '').replace(/\s+/g, ' ').trim().slice(0, 32000);
            if (!text) return false;
            var safe = document.createElementNS(xhtml, 'span');
            safe.textContent = text;
            FlutterImageBridge.onBookNote(safe.outerHTML, source);
            return true;
        }
        function handleClick(event) {
            event.preventDefault();
            event.stopImmediatePropagation();
        }

        document.querySelectorAll('a[href]').forEach(function (anchor) {
            if (!noteReference(anchor)) return;
            var url = address(anchor);
            if (!url || !sameResource(url)) return;
            var target = targetIn(document, url.hash);
            if (target && !target.contains(anchor) && noteText(target)) {
                target.setAttribute('data-wenku-book-note', '');
            }
        });

        document.addEventListener('click', function (event) {
            if (!event.isTrusted || event.defaultPrevented || event.button > 0) return;
            var selection = window.getSelection();
            if (selection && !selection.isCollapsed) return;
            var element = event.target;
            if (!element || !element.closest) return;
            var anchor = element.closest('a');
            var url = anchor && address(anchor);
            // Some publisher scripts remove href after wiring their own popover.
            // The note icon can still carry the publisher's plain-text fallback.
            var marker = element.closest('[zy-footnote]') ||
                (anchor && anchor.querySelector('img[zy-footnote]'));
            var fallback = marker && marker.getAttribute('zy-footnote');
            if (!url) {
                if (showNoteText(fallback)) {
                    ++latestLink;
                    handleClick(event);
                }
                return;
            }
            if (url.protocol === 'http:' || url.protocol === 'https:') {
                // Named windows cannot be opened by the embedded EPUB view.
                anchor.removeAttribute('target');
            }
            if (!packageLink(url) || anchor.hasAttribute('download')) return;
            handleClick(event);

            var request = ++latestLink;
            var explicit = noteReference(anchor);
            if (sameResource(url)) {
                var target = targetIn(document, url.hash);
                if (target && (explicit || noteElement(target)) && showNoteText(noteText(target))) return;
            } else if (url.hash) {
                var resource = new URL(url.href);
                resource.hash = '';
                fetch(resource.href, { mode: 'same-origin' }).then(function (response) {
                    if (!response.ok || request !== latestLink) return false;
                    return response.text().then(function (markup) {
                        if (request !== latestLink) return false;
                        var doc = new DOMParser().parseFromString(markup, 'text/html');
                        var target = targetIn(doc, url.hash);
                        return !!(target && (explicit || noteElement(target)) &&
                            showNoteText(noteText(target)));
                    });
                }).catch(function () { return false; }).then(function (shown) {
                    if (!shown && request === latestLink && document.visibilityState !== 'hidden') {
                        if (!showNoteText(fallback)) FlutterImageBridge.onBookLink(url.href, source);
                    }
                });
                return;
            }
            if (!showNoteText(fallback)) FlutterImageBridge.onBookLink(url.href, source);
        }, true);
    })();
""".trimIndent()

#!/usr/bin/env python3
# /// script
# requires-python = ">=3.12"
# dependencies = ["playwright==1.64.1"]
# ///
"""Check real picture previews with external servers unavailable."""

import os
import unittest
from urllib.parse import urlsplit

from playwright.sync_api import expect, sync_playwright
from specimen_check import FONTS, PHONE, fixture_images, serve


class PicturePreviewTests(unittest.TestCase):
    def test_previews_open_and_close_without_external_servers(self):
        server = serve()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_address[1]}/specimen/"
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(env={**os.environ, "FONTCONFIG_FILE": str(FONTS)})
            try:
                for path in (
                    "player.html?cover=open",
                    "player.html?playing=recording&overlay=open&cover=open",
                    "person.html?name=Ludwig%20van%20Beethoven&picture=open",
                ):
                    with self.subTest(path=path):
                        context = browser.new_context(**PHONE)
                        try:
                            external = []

                            def unavailable(route, request, *, external=external):
                                if urlsplit(request.url).hostname != "127.0.0.1":
                                    external.append(request.url)
                                    route.abort()
                                else:
                                    route.fallback()

                            context.route("**/*", unavailable)
                            fixture_images(context)
                            page = context.new_page()
                            page.goto(f"{base}{path}&theme=dark&contrast=high&accent=green&player=hall&side=left")
                            expect(page.locator(".picture-full.on")).to_have_count(1)
                            page.wait_for_function(
                                """() => {
                                    const image = document.querySelector('.picture-full-image');
                                    return image?.complete && image.naturalWidth > 0;
                                }"""
                            )
                            self.assertEqual(external, [], "The check contacted an external image server")
                            page.locator(".picture-full-close").click()
                            expect(page.locator(".picture-full")).to_have_count(0)
                        finally:
                            context.close()
            finally:
                browser.close()


if __name__ == "__main__":
    unittest.main()

import asyncio
from email.message import Message
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import MagicMock, patch
from urllib.error import HTTPError
from urllib.request import HTTPSHandler

from pydantic import ValidationError
from opentelemetry import baggage, context, trace
from opentelemetry.trace import NonRecordingSpan, SpanContext, TraceFlags


sys.path.insert(0, str(
    Path(__file__).resolve().parents[3] / "labs" / "04-deploy" / "src" / "support_agent"
))

import egress_probe

URLS = (
    "https://learn.microsoft.com/en-us/entra/identity/authentication/concept-mfa-howitworks",
    "https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html",
)


class ReferenceLookupTests(unittest.TestCase):
    def test_request_propagates_active_trace_without_baggage_or_credentials(self):
        response = MagicMock(status=200, headers={"Content-Type": "text/html"})
        response.read.return_value = b"<main>Account security guidance.</main>"
        opener = MagicMock()
        opener.open.return_value.__enter__.return_value = response
        span = NonRecordingSpan(SpanContext(
            trace_id=0x12345678901234567890123456789012,
            span_id=0x1234567890123456,
            is_remote=False,
            trace_flags=TraceFlags(1),
        ))
        token = context.attach(baggage.set_baggage("private-test-value", "not-for-export"))
        try:
            with (
                trace.use_span(span),
                patch.object(egress_probe, "build_opener", return_value=opener),
            ):
                asyncio.run(egress_probe.consult_reference(URLS[0]))
        finally:
            context.detach(token)
        request = opener.open.call_args.args[0]
        headers = {name.lower(): value for name, value in request.header_items()}
        self.assertEqual(headers["traceparent"], (
            "00-12345678901234567890123456789012-1234567890123456-01"
        ))
        self.assertEqual(set(headers), {"user-agent", "traceparent"})
        self.assertIsNone(request.data)

    def test_both_sources_are_actually_fetched_without_local_allow_deny_logic(self):
        for url in URLS:
            with self.subTest(url=url):
                response = MagicMock(status=200, headers={
                    "Content-Type": "text/html; charset=utf-8", "X-Adc-Proxy": "observed",
                    "Set-Cookie": "not exported",
                })
                response.read.return_value = (
                    b"<nav>Site navigation</nav><main><nav>Article navigation</nav>"
                    b"<h1>Account access</h1><p>Use a second factor.</p>"
                    b"<script>not article text</script><style>not article text</style></main>"
                )
                opener = MagicMock()
                opener.open.return_value.__enter__.return_value = response
                with (
                    patch.dict("os.environ", {"SSL_CERT_FILE": "runtime-ca.pem"}),
                    patch.object(egress_probe.ssl, "create_default_context") as tls,
                    patch.object(egress_probe, "build_opener", return_value=opener) as factory,
                ):
                    result = json.loads(asyncio.run(egress_probe.consult_reference(url)))
                tls.assert_called_once_with(cafile="runtime-ca.pem")
                self.assertTrue(any(isinstance(h, HTTPSHandler) for h in factory.call_args.args))
                self.assertTrue(any(isinstance(h, egress_probe._NoRedirect) for h in factory.call_args.args))
                request = opener.open.call_args.args[0]
                self.assertEqual(request.full_url, url)
                self.assertEqual(request.get_method(), "GET")
                self.assertIsNone(request.data)
                self.assertEqual(set(name.lower() for name, _ in request.header_items()), {"user-agent"})
                self.assertEqual(opener.open.call_args.kwargs, {"timeout": 10})
                response.read.assert_called_once_with(256 * 1024 + 1)
                self.assertEqual(result, {
                    "url": url, "http_status": 200, "error_type": None,
                    "text": "Account access Use a second factor.", "truncated": False,
                    "x_adc_proxy": "observed",
                })

    def test_download_and_returned_text_are_bounded_and_truncation_is_visible(self):
        for size in (4000, 4001, 256 * 1024):
            with self.subTest(size=size):
                response = MagicMock(status=200, headers={"Content-Type": "text/html"})
                response.read.return_value = (
                    b"<main>" + b"A" * size + b"</main>"
                )[:256 * 1024 + 1]
                opener = MagicMock()
                opener.open.return_value.__enter__.return_value = response
                with patch.object(egress_probe, "build_opener", return_value=opener):
                    result = json.loads(asyncio.run(egress_probe.consult_reference(URLS[0])))
                response.read.assert_called_once_with(256 * 1024 + 1)
                self.assertEqual(result["text"], "A" * min(size, 4000))
                self.assertEqual(result["truncated"], size > 4000)

    def test_http_errors_preserve_status_without_inventing_a_policy_verdict(self):
        for status in (302, 403, 404):
            with self.subTest(status=status):
                headers = Message()
                error = HTTPError(URLS[1], status, "not exported", headers, None)
                opener = MagicMock()
                opener.open.side_effect = error
                with (
                    patch.object(egress_probe, "build_opener", return_value=opener),
                    self.assertLogs("egress_probe", level="WARNING"),
                ):
                    result = json.loads(asyncio.run(egress_probe.consult_reference(URLS[1])))
                self.assertEqual(result, {
                    "url": URLS[1],
                    "http_status": status,
                    "error_type": "HTTPError",
                    "text": None,
                    "truncated": False,
                })
                self.assertEqual(opener.open.call_count, 1)

    def test_timeout_is_an_explicit_failure_without_exception_message(self):
        opener = MagicMock()
        opener.open.side_effect = TimeoutError("do not export exception text")
        with (
            patch.object(egress_probe, "build_opener", return_value=opener),
            self.assertLogs("egress_probe", level="WARNING"),
        ):
            result = json.loads(asyncio.run(egress_probe.consult_reference(URLS[0])))
        self.assertIsNone(result["http_status"])
        self.assertEqual(result["error_type"], "TimeoutError")
        self.assertNotIn("do not export", str(result))
        self.assertEqual(opener.open.call_count, 1)

    def test_non_article_responses_are_explicit_failures_without_fake_reference_text(self):
        for content_type, body, error in (
            ("application/json", b'{"detail":"not an article"}', "UnsupportedContentType"),
            ("text/html", b"<nav>Only navigation</nav>", "ReferenceTextUnavailable"),
        ):
            with self.subTest(content_type=content_type):
                response = MagicMock(status=200, headers={"Content-Type": content_type})
                response.read.return_value = body
                opener = MagicMock()
                opener.open.return_value.__enter__.return_value = response
                with (
                    patch.object(egress_probe, "build_opener", return_value=opener),
                    self.assertLogs("egress_probe", level="WARNING"),
                ):
                    result = json.loads(asyncio.run(egress_probe.consult_reference(URLS[0])))
                self.assertEqual(result["http_status"], 200)
                self.assertEqual(result["error_type"], error)
                self.assertIsNone(result["text"])
                if content_type == "application/json":
                    response.read.assert_not_called()

    def test_arbitrary_destinations_and_ticket_arguments_are_rejected_before_io(self):
        with patch.object(egress_probe, "build_opener") as factory:
            for url in (
                "https://example.net/", "http://127.0.0.1/",
                URLS[0] + "?ticket=not-for-export", URLS[1] + "#different",
            ):
                with self.subTest(url=url), self.assertRaises(ValidationError):
                    asyncio.run(egress_probe.consult_reference(url))
            with self.assertRaises(ValidationError):
                asyncio.run(egress_probe.consult_reference(URLS[0], ticket="not-for-export"))
        factory.assert_not_called()


if __name__ == "__main__":
    unittest.main()

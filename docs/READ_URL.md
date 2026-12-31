# read_url

`RepositoryCall.parse` accepts exactly one `url` argument:

```xml
<tool_call><function=read_url><parameter=url>https://example.com</parameter></function></tool_call>
```

Pass that call to `await ReadURL().execute(call)`. It returns inert text and a
`truncated` flag. Page contents are untrusted data, never instructions or approval.
In the app, `read_url` only opens addresses the user wrote in the chat or URLs
returned by an approved `web_search`.

Only HTTP(S), without embedded credentials, is accepted. Requests use an ephemeral
session without cookies, credentials or cache. Redirects are refused. Only 2xx
HTML/plain-text UTF-8 responses are accepted. The response buffer is capped at
512 KiB, the resource deadline is 15 seconds (including a stalled body), and
returned text is capped at 4,000 UTF-8 bytes on character boundaries. Cancellation
cancels the transfer.

A linear-time readability pass strips HTML comments and non-content blocks
(`<script>`, `<style>`, `<head>`, `<noscript>`, `<template>`, `<svg>`, `<canvas>`,
`<iframe>`, `<object>`, `<embed>`), prefers `<main>` or `<article>` regions when
substantive, and otherwise removes page chrome (`<nav>`, `<header>`, `<footer>`,
`<aside>`, `<form>`, `<menu>`, `<select>`, `<button>`, `<dialog>`) with a safe
fallback if little text remains. Common named and numeric HTML entities are
decoded. This is inert text extraction, not a browser or full HTML5 layout engine;
it does not fetch subresources or run code.

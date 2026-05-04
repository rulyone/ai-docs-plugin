# Fallback extraction (no `<link rel="alternate">`)

When `find-md-source.sh` returns `no-hint`, the agent should attempt these fallbacks in order. **Do NOT load the full HTML into main context** — keep all extraction inside the agent's Bash sandbox.

## 1. Try the `.html` → `.md` URL convention

Many ai-docs sites pair `q2.html` with `q2.md` at the same path. Test:

```bash
URL="https://example.com/decks/q2.html"
GUESSED="${URL%.html}.md"
if curl -fsI --max-time 10 "$GUESSED" >/dev/null; then
  fetch-md.sh "$GUESSED"
fi
```

If the HEAD request returns 200, run `fetch-md.sh` and return the path.

## 2. Strip the HTML to plain text

If no `.md` companion exists, fall through to a one-shot HTML-to-text conversion:

```bash
# Preferred: pandoc
pandoc -f html -t plain "$URL" -o /tmp/$(basename "${URL%.html}").txt 2>/dev/null \
  || (curl -fsSL --max-time 30 "$URL" | html2text > /tmp/$(basename "${URL%.html}").txt)
```

Return the path. Note in your response that the source had no AI-friendly markdown companion, so the user is reading a derived plain-text extract.

## 3. Last resort: report the URL only

If both above fail (network errors, missing tools), return to main: "Couldn't extract `$URL`. Please open it in a browser to review." Do NOT load the raw HTML into context.

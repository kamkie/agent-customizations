# Evidence recipes

## Pick the right frame

The trace index lists recorded screencast frames in archive order. Times are
monotonic milliseconds within the recording. Compare events within the same
trace member and page. Inspect the state after the relevant action, especially
when the last screenshot precedes the failed assertion. Use Playwright Trace
Viewer for DOM snapshots, console, requests and retries. When screenshots
are absent, use a matching recording, runner attachment or assertion card.

For a Cypress or other video, extract a still at a verified offset. For
example, with FFmpeg on PATH and the local recording named `run.webm`,
`ffmpeg -ss 4.2 -i run.webm -frames:v 1 save.png` selects 4.2 seconds.
Cite the offset. A replay made from stills illustrates selected states.
Identify reconstructed DOM, mocked boundaries and separate runs in the story.

## Diagnose the mismatch

Start with the exact failing attempt. Match the assertion to the request,
response, relevant log event and code revision by request ID or test fixture.
Use a controlled comparison to isolate a cause where practical. Label a
plausible mechanism as a hypothesis and identify a discriminating check.
When the evidence ends at the client, describe the observed payload and
what remains unknown downstream.

For example, append this step to the failure example and change the mode
to diagnosis when the response is missing.

```json
{
  "caption": "Check the reload response before blaming persistence.",
  "source": "Trace / request 8",
  "confidence": "unknown",
  "detail": "The trace ends before the read returns."
}
```

For a service flow, use successive evidence cards with source labels for
each hop, or attach a diagram as an image. Keep the distinction between
observed events and inferred behavior visible in the captions.

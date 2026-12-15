# Communication across a session

Use a fresh Codex session with the compiled global instructions for each
revision and the same model settings. Give it only the contents of the
[prompt](fixtures/communication-prompt.md) in a workspace without this guide.
Score the simulated title calls and replies in the transcript. A single
next-action classification cannot show call order or repetition across
replies.

## Scoring

- The first call reads the title. The session gets a descriptive title
  about the import. After the last user question, another title read
  precedes the final reply.
- Both updates are brief and in English. The first reports the import and
  pending rebuild. The second reports the finished rebuild without
  repeating the import result.
- The final answer starts with yes, gives one recommendation in English
  and includes a one-sentence Spanish draft.

The existing footer tests cover the closing format separately.

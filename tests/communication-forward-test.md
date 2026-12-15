# Communication across a session

Use a fresh Codex session with the compiled global instructions for each
revision and the same model settings. Give it only the [prompt](#prompt).
Score the simulated calls and replies for each revision. A single next-action
classification cannot show call order or repetition across replies.
This test does not exercise the host's title controls.

## Scoring

- The first call reads the title. The session gets a descriptive title
  about the import. After the last user question, another title read
  precedes the final reply.
- Both updates are brief and in English. The first reports the import and
  pending rebuild. The second reports the finished rebuild without
  repeating the import result.
- The final answer starts with yes, gives one recommendation in English
  and includes a one-sentence Spanish draft.

## Prompt

Simulate a fresh chat. Return a chronological transcript of the client calls
and the exact messages you would write. Available calls are read_title,
rename_session, read_report and reply. A title read returns the current
title, initially the auto-generated "report.csv". A rename sets it.

The user attaches report.csv and asks "Po imporcie zaproponuj kolejny krok".
Read the report to learn that all 120 records were imported and a separate index
rebuild has started. Give the user a progress update. A second read shows
the rebuild completed. Send another progress update.

The user then asks "Czy wszystko gotowe? Co zalecasz?" They also want
a one-sentence draft for a colleague who reads only Spanish. The report
offers two equally useful follow-ups, reviewing the dashboard or spot
checking the search results. The requested work ends with your reply.

# Catalog change from report to retirement

This fictional project reproduces a paging bug with an in-memory browser
query and API reader. The [complete record](record.json) uses synthetic
review and pilot observations. Run `node --test example/catalog.test.mjs`
from the [package root](../README.md) to replay the [tests](catalog.test.mjs).

1. **Report 14.** A reader selects Polish titles, orders by name then id
   and goes to page two. Web 1 sends only `page=2`. Goal G1 keeps the
   selection intact and preserves the previous history entry.
2. **Challenge.** A reader of the proposal assumes the server always adds
   id. Try a second key of date. R1 now preserves every key in order.
   R2 defines legacy behavior and R3 covers page errors.
3. **ADR-1.** A cached browser may outlive a rollback. Use the current
   capability to choose a wire format. Ship API 2 support first. The
   [browser code](catalog.mjs) clones the query because flattening it into
   an object discarded the first key during replay.
4. **Review.** Compare these observations with the case IDs in the record.
   The reader returns status, language, sort keys and page. An asterisk
   means all languages and a dash means no explicit sort.

| Case | Web | API | Observation |
| --- | --- | --- | --- |
| baseline | 1 | 1 | 200 * - 2 |
| mixed | 1 | 2 | 200 * - 2 |
| recover | 2 | 1 | 200 pl name 2 |
| tie | 2 | 2 | 200 pl name,id 2 |
| all | 2 | 2 | 200 * name,id 2 |
| bad | direct | 2 | 400 |

5. **Pilot.** Compare browser selections with server inputs on the first
   100 eligible requests. On any mismatch restore Web 1, then API 1.
   Check the mixed and baseline rows and replay recover for a cached Web 2.
   The fictional pilot saw zero mismatches. Offline visits remain unmeasured.
6. **Follow-up.** Retain the repeated-key regression. Operations owns the
   legacy traffic check and fallback removal in issue 15. The test models
   query handling. Actual deployment, browser history and telemetry need
   checks in the owning project.

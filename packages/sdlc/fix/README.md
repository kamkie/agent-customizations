# Paging should keep the selected language

The catalog list loses its language filter on page two. Its URL also contains
two sort keys. A user expects the same results in the same order, starting at
the next page.

Start with `?language=pl&sort=name&sort=id&page=1`. Switch to page two.
Rebuilding the query from a page number loses the filters. Converting the
query to a plain object collapses repeated sort keys. The repair copies the
query and changes just the page.

Run `node --test paging.test.mjs` from this directory. The [example](paging.test.mjs)
shows both failure modes, checks the repaired URL and protects the previous
page's history entry. In the actual application, also drive the page control
and inspect the request, displayed language and Back navigation.

A review note can say “Paging now keeps the language and both sort keys.
The previous URL still opens page one.” Attach the check that supports it.
If the application resets the page when changing filters, also exercise that
distinct interaction.

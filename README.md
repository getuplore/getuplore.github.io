# Uplore

The Uplore home page: one place for every subject, for the whole family.

- Live at https://getuplore.github.io/
- **Maths** (Pip Maths) lives in its own repository, [getuplore/maths](https://github.com/getuplore/maths), served at https://getuplore.github.io/maths/
- English, Computers and French are coming.

Learners, progress and the family sign-in are shared with every subject automatically, because all pages are on the same web address.

The page is a single file (`index.html`) with no build step.

## Admin page

`admin/` is the owner's dashboard (https://getuplore.github.io/admin/): an overview of every subject, every level and lesson with how learners are doing, and the database's health. It shows totals only, never names or emails.

- `admin/index.html` is the page. `admin/data.js` is the only file that talks to the database, so a move to another database only changes that file.
- Daily activity, lessons mastered, practice time and "right first try" come from `supabase/admin-dashboard.sql`. Run it once in Supabase (SQL Editor → paste → Run) after the Maths and English setup. Until then the page shows the older totals.

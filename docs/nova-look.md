# Nova's look

Nova has one colour palette, kept in [`theme.yml`](../ansible/group_vars/all/theme.yml) and used everywhere it shows itself: the fish prompt, the Zellij theme, `bat` (also for man pages), micro, Homepage, Caddy's own pages and the console login banner. Every themed file is a template that takes its colours from there, so changing a colour is one line in `theme.yml` and one deploy.

`make preview` (from `ansible/`) renders every themed file and a page of swatches into `.cache/preview`, to try colours without deploying anything.

## The palette

<!-- swatches: replaced by scripts/docs/prepare_site.py with swatches from theme.yml when the site is built -->
The swatches are drawn on the docs website; the values themselves are in [`theme.yml`](../ansible/group_vars/all/theme.yml).
<!-- /swatches -->

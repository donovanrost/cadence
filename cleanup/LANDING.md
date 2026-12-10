# Notes for the landing PRs

- D4 (commanding security review): boot no longer deletes the legacy `user_bootstrap_admin`. Existing dev databases keep that user and its `bootstrap_env` credential until `dev/stack reset`. Say so in the PR, and tell agents to reset.

# snowflake-devops

POC repository for testing DCM Projects + GitHub Actions (test objects only, e.g. `TD_TEST`).

Layout (mirrors the real projects): one DCM project per folder `<project>/dcm_<project>/` (`manifest.yml` + `sources/`):

| Project | Targets | Notes |
|---|---|---|
| `platform` | `DCM_DEV`, `DCM_STAGING`, `DCM_PROD`, `DCM_CENTRALIZED` | Privileged: never deployed from the generated `dev` branch |
| `governance` | `DCM_GOV` | Privileged, centralized: planned and deployed with PROD |
| `common`, `bronze`, `master_data`, `sales` | `DCM_DEV`, `DCM_STAGING`, `DCM_PROD` | |

Deployment order, targets and GitHub environments: `.github/scripts/dcm_matrix.sh`.

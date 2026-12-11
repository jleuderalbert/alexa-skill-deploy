> **Archived (2026-12-12).** Development continues in a private repository; this repository is read-only and no longer maintained. Its last state stays available as a reference.

# alexa-skill-deploy

GitHub Action that uploads an [ASK skill package](https://developer.amazon.com/en-US/docs/alexa/smapi/skill-package-api-reference.html)
(`skill.json` + `interactionModels/custom/<locale>.json`) to the
**development** stage of an existing Alexa skill via SMAPI, then waits until
the manifest and interaction model builds finish. On failure it prints
Amazon's response body (e.g. manifest violations) without the access token.

Used by [audiobookshelf-alexa](https://github.com/jleuderalbert/audiobookshelf-alexa)
(Lambda endpoint) and `music-assistant-alexa` (HTTPS endpoint).

## Usage

```yaml
- uses: actions/checkout@v5
- uses: jleuderalbert/alexa-skill-deploy@v1
  with:
    skill-id: ${{ vars.ALEXA_SKILL_ID }}
    vendor-id: ${{ vars.ASK_VENDOR_ID }}
    ask-refresh-token: ${{ secrets.ASK_REFRESH_TOKEN }}
    # optional:
    # package-dir: skill-package
    # endpoint: arn:aws:lambda:us-east-1:123456789012:function:my-skill
    # locales: de-DE
    # enable-testing: 'true'
    # dry-run: 'true'
```

| Input | Default | Description |
|-------|---------|-------------|
| `skill-id` | (required) | Alexa skill ID |
| `vendor-id` | (required) | Amazon developer vendor ID |
| `ask-refresh-token` | (required) | Refresh token of an ASK CLI login with access to the skill |
| `package-dir` | `skill-package` | Skill package directory |
| `endpoint` | from `skill.json` | Custom endpoint URI to write into the manifest (Lambda ARN or `https://` URL); other endpoint fields such as `sslCertificateType` are kept |
| `locales` | all in `skill.json` | Space-separated locales to deploy; others are removed from the uploaded manifest |
| `enable-testing` | `false` | Enable the skill for testing on the development stage |
| `dry-run` | `false` | Only print what would be uploaded |
| `ask-cli-version` | `2.30.7` | ask-cli version |
| `node-version` | `24` | Node.js version |

### Refresh token

The action writes a minimal ASK CLI profile holding only the refresh token
(the CLI's environment-variable profile doesn't work for `smapi` commands).
Take it from a local ASK CLI login and store it as a secret without printing
it:

```sh
jq -r '.profiles.default.token.refresh_token' ~/.ask/cli_config | gh secret set ASK_REFRESH_TOKEN
```

Regenerate with `ask util generate-lwa-tokens` if that login is revoked.

## Local use and creating a skill

`deploy-skill-package.sh` also runs locally with the default ASK CLI profile,
from the directory containing the skill package. It takes the same settings as
environment variables (`SKILL_ID`, `PACKAGE_DIR`, `ENDPOINT`, `LOCALES`,
`ENABLE_TESTING=1`, `DRY_RUN=1`).

The action only updates existing skills. To create one, run the script once
locally with an empty `SKILL_ID` and `CREATE_IF_MISSING=1`; it prints the new
skill's ID, which you then store (e.g. as the repository variable
`ALEXA_SKILL_ID`):

```sh
CREATE_IF_MISSING=1 ENABLE_TESTING=1 path/to/alexa-skill-deploy/deploy-skill-package.sh
```

## Releases

Consumers pin the major tag `v1`. After a compatible change, move it:
`git tag -f v1 && git push -f origin v1`.

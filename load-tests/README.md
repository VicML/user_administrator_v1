# Staging JMeter scenario

`staging-create-and-read-10-users.jmx` gets one OAuth client-credentials token,
creates 10 distinct users, then fetches and verifies those same 10 users by ID.
It runs sequentially with one thread; this is a staging smoke scenario, not a
concurrency or capacity benchmark. The token endpoint is called once, so the
default application quota (10 token requests per client per minute) is not
exhausted.

Set `STAGING_API_URL` to the base URL of your staging service. Set
`STAGING_CLIENT_ID` and `STAGING_CLIENT_SECRET` in the environment; the test
plan does not contain project or credential values. The OAuth client must have
`users:read` and `users:write` scopes.

The wrapper uses JMeter 5.6.3 or newer from `PATH`, or downloads the pinned
Apache JMeter 5.6.3 release into the user's cache after verifying its SHA-512
checksum. Java 8 or newer must be installed (Java 17 is recommended). On Debian
or Ubuntu, install the runtime with:

```bash
sudo apt-get update && sudo apt-get install -y openjdk-17-jre-headless
```

The wrapper prompts securely for the client
credentials if they are not already in the environment. When credentials are
missing, it can create a new staging client in Firestore after confirmation.
That requires ADC credentials with permission to create Firestore documents in
the staging project identified by `STAGING_PROJECT_ID` (or entered at the
prompt).
The wrapper writes results and logs under `/tmp` by default and returns failure
if any JMeter sample failed:

```bash
bash scripts/run_staging_jmeter.sh
unset STAGING_CLIENT_SECRET
```

Answer `y` to create a client when prompted, or `n` to enter credentials for an
existing client. A new secret is held in the wrapper process and is not printed
to the terminal. To provision one separately and display its secret once, run:

```bash
bash scripts/provision_staging_jmeter_client.sh staging-jmeter-manual-01
```

Set `STAGING_API_URL` and `STAGING_PROJECT_ID` to provide the staging endpoint
and project without prompts. Set
`JTL_OUTPUT` or `JMETER_LOG` to override the default result and log paths.

The test creates 10 persistent records in staging and does not delete them.
Use a dedicated test client and distinct client IDs for test runs. JMeter's JTL
output is written outside the repository and should be reviewed for failures.

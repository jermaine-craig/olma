# Security Policy

## Supported Versions

Security fixes are applied to the current `main` branch and the latest public release of Olma.

## Reporting a Vulnerability

Do not open a public issue for a suspected vulnerability. Report it privately through GitHub: open the **Security** tab of this repository and choose **Report a vulnerability**. Include:

- A clear description of the issue
- Steps to reproduce
- Impact and affected versions, if known
- Any proof of concept that avoids exposing private user data

Expected response:

- Acknowledgement within 3 working days
- Initial triage within 7 working days
- A fix plan or risk acceptance once the issue is understood

## Security Baseline

Olma is a local-first dictation app. The default posture is to keep recordings, transcripts, API keys, and model files local unless the user explicitly enables a cloud feature.

Required controls:

- Store API keys in Keychain, not UserDefaults
- Do not log transcript text, selected text, active document text, or API keys
- Verify managed model downloads against a trusted size and SHA-256 manifest
- Keep cloud requests on an ephemeral HTTP client with status and response-size validation
- Keep release entitlements minimal
- Run build, tests, secret scanning, dependency scanning, and CodeQL before release

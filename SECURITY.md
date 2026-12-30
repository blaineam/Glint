# Security

Glint listens for your brightness and volume keys and talks to your monitor over its display cable. Those are sensitive things to get wrong.

## How to report a problem

Please report it privately, so it can be fixed before anyone can misuse it:

1. Open this repository's **Security** tab.
2. Choose **Report a vulnerability**.
3. Tell us what you found, how to reproduce it, and which version or commit you tested.

Please do not open a public issue or share details elsewhere until a fix is out. Please leave real
personal data, passwords and keys out of the report; made-up examples are plenty.

## What to expect

- A reply within a few days.
- A fix as quickly as we can make a safe one.
- Credit in the release notes, unless you would rather stay unnamed.

## What is in scope

- **Key interception:** the event tap that catches media keys, and anything that lets other software abuse it or read your typing.
- **Display talking (DDC/CI):** the code that sends commands to monitors. Look for ways to send commands you did not ask for, or to hang or damage a display.
- **Permissions:** anything that uses Accessibility or other access beyond what the feature needs.
- **Install and update paths:** the Mac app, the Windows installer and MSIX package, and the Linux packages, and anything that could make you run code that is not ours.
- **Privacy:** Glint should send nothing off your computer. Anything that does is a bug.

## What is not in scope

- Someone who already has full control of your Mac or your user account.
- Monitors that ignore DDC commands; those are welcome as ordinary issues.

## Reviewing Glint for your organization

[SECURITY-REVIEW.md](SECURITY-REVIEW.md) lists what Glint accesses on each system and how to check it.

## Supported versions

Only the latest release gets security fixes. Please update before reporting, if you can.

Thank you for helping keep your screens and keys safe.

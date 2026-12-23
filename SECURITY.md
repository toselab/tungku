# Security

## Report a problem

Report a security problem in private: on this repository's **Security** tab choose **Report a vulnerability**. Do not open a public issue for it.

Say what you did, what happened and which version of Tungku and of macOS you use. This is a small project: an answer can take a few days. There is no bounty.

## What counts

- Anything that lets another device, another user of the Mac or a web page reach a site, a database or a file that Tungku was meant to keep on this Mac.
- A download or an update that Tungku accepts without the right checksum or signature.
- A problem in the `tungku` command, in the connection for AI agents or in a file Tungku writes.

A problem inside a program Tungku installs (PHP, MySQL, nginx and the others) belongs to that program's maker. Report it there, and tell us too, so that Tungku offers the fixed version quickly.

## Which versions get fixes

The latest release only.

## How Tungku is built to be safe

- The web server refuses every caller that is not this Mac until you share a site; every other server listens on this Mac only.
- A site reaches the internet only while its "Public link" switch is on.
- Every program is pinned by SHA-256, and every update of the app is signed.
- No account, no tracking, no root helper.

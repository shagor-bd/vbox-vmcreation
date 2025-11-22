# Root Cause Analysis: Apt Update Failure on loadbalancer01

## Incident Summary

**Date:** November 21, 2025
**Affected Host:** loadbalancer01 (172.16.16.21)
**Issue:** `apt update` failed with "500 Cache Error" and "503 No such process".

## Root Cause

A **transparent network proxy** (Apt-Cacher-NG) was intercepting outbound HTTP (port 80) traffic to Ubuntu archives and failing.

### Evidence

1. **No Local Proxy:** Checked `/etc/apt/` configuration and environment variables; no local proxy was configured.
2. **Interception Confirmed:**
   - Command: `curl -v http://archive.ubuntu.com/ubuntu`
   - Result: Received a 503 error from a server identifying itself as `Debian Apt-Cacher NG/3.7.4`. This confirms an upstream device was intercepting the traffic.
3. **HTTPS Bypass:**
   - Command: `curl -I https://archive.ubuntu.com/ubuntu/`
   - Result: HTTP 200 OK. The transparent proxy could not intercept encrypted HTTPS traffic.

## Resolution

**Action Taken:** Switched APT sources to use HTTPS.

- **File Modified:** `/etc/apt/sources.list.d/ubuntu.sources`
- **Change:** Replaced all instances of `http://` with `https://`.

**Outcome:** `apt update` now connects directly to Ubuntu mirrors via HTTPS, bypassing the faulty transparent proxy.

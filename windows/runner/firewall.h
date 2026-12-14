#ifndef RUNNER_FIREWALL_H_
#define RUNNER_FIREWALL_H_

#include <flutter/encodable_value.h>
#include <windows.h>

namespace hyperlane {

// Reads Windows Defender Firewall's view of this executable for the network
// profile(s) in use right now. Keys: "firewallOn", "publicNetwork",
// "allowed", "blocked" (all bool), or "error" (string) when the firewall
// service cannot be asked.
flutter::EncodableMap FirewallStatus();

// Replaces this executable's inbound firewall rules with one "allow" rule,
// through an elevated netsh (Windows shows its admin prompt). Covers
// private and domain networks, plus public ones when |include_public|.
// Returns false if it could not start, for example when the prompt was
// declined.
bool FixFirewall(HWND owner, bool include_public);

}  // namespace hyperlane

#endif  // RUNNER_FIREWALL_H_

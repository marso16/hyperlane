#include "firewall.h"

#include <netfw.h>
#include <oleauto.h>
#include <shellapi.h>
#include <wrl/client.h>

#include <algorithm>
#include <cwctype>
#include <string>

using Microsoft::WRL::ComPtr;

namespace hyperlane {
namespace {

// NET_FW_IP_PROTOCOL_ANY; not every SDK header set names it.
constexpr long kAnyProtocol = 256;

std::wstring ExePath() {
  wchar_t buffer[MAX_PATH * 4];
  const DWORD length =
      GetModuleFileNameW(nullptr, buffer, static_cast<DWORD>(std::size(buffer)));
  return std::wstring(buffer, length);
}

std::wstring Lower(std::wstring text) {
  std::transform(text.begin(), text.end(), text.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(std::towlower(c));
  });
  return text;
}

flutter::EncodableValue Key(const char* name) {
  return flutter::EncodableValue(std::string(name));
}

}  // namespace

flutter::EncodableMap FirewallStatus() {
  flutter::EncodableMap out;
  ComPtr<INetFwPolicy2> policy;
  if (FAILED(CoCreateInstance(__uuidof(NetFwPolicy2), nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&policy)))) {
    out[Key("error")] = flutter::EncodableValue(std::string("Firewall service unavailable"));
    return out;
  }

  long profiles = 0;
  policy->get_CurrentProfileTypes(&profiles);

  bool firewall_on = false;
  const NET_FW_PROFILE_TYPE2 kinds[] = {NET_FW_PROFILE2_DOMAIN,
                                        NET_FW_PROFILE2_PRIVATE,
                                        NET_FW_PROFILE2_PUBLIC};
  for (const NET_FW_PROFILE_TYPE2 kind : kinds) {
    if ((profiles & kind) == 0) continue;
    VARIANT_BOOL on = VARIANT_FALSE;
    if (SUCCEEDED(policy->get_FirewallEnabled(kind, &on)) && on == VARIANT_TRUE) {
      firewall_on = true;
    }
  }

  // Look for inbound rules for this exact executable that apply to the
  // network in use. A block rule wins over an allow rule, as in Windows.
  bool allowed = false;
  bool blocked = false;
  ComPtr<INetFwRules> rules;
  ComPtr<IUnknown> enum_unknown;
  ComPtr<IEnumVARIANT> rule_enum;
  if (SUCCEEDED(policy->get_Rules(&rules)) &&
      SUCCEEDED(rules->get__NewEnum(&enum_unknown)) &&
      SUCCEEDED(enum_unknown.As(&rule_enum))) {
    const std::wstring exe = Lower(ExePath());
    VARIANT item;
    VariantInit(&item);
    ULONG fetched = 0;
    while (rule_enum->Next(1, &item, &fetched) == S_OK && fetched == 1) {
      ComPtr<INetFwRule> rule;
      if (item.vt == VT_DISPATCH && item.pdispVal != nullptr) {
        item.pdispVal->QueryInterface(IID_PPV_ARGS(&rule));
      }
      VariantClear(&item);
      if (!rule) continue;

      BSTR app = nullptr;
      if (FAILED(rule->get_ApplicationName(&app)) || app == nullptr) continue;
      const bool mine = Lower(std::wstring(app, SysStringLen(app))) == exe;
      SysFreeString(app);
      if (!mine) continue;

      VARIANT_BOOL enabled = VARIANT_FALSE;
      NET_FW_RULE_DIRECTION direction = NET_FW_RULE_DIR_OUT;
      long rule_profiles = 0;
      long protocol = 0;
      NET_FW_ACTION action = NET_FW_ACTION_ALLOW;
      rule->get_Enabled(&enabled);
      rule->get_Direction(&direction);
      rule->get_Profiles(&rule_profiles);
      rule->get_Protocol(&protocol);
      rule->get_Action(&action);
      if (enabled != VARIANT_TRUE || direction != NET_FW_RULE_DIR_IN) continue;
      if ((rule_profiles & profiles) == 0) continue;
      // Transfers use TCP; a rule for UDP alone does not let files in.
      if (protocol != NET_FW_IP_PROTOCOL_TCP && protocol != kAnyProtocol) continue;
      if (action == NET_FW_ACTION_BLOCK) {
        blocked = true;
      } else {
        allowed = true;
      }
    }
  }

  out[Key("firewallOn")] = flutter::EncodableValue(firewall_on);
  out[Key("publicNetwork")] = flutter::EncodableValue((profiles & NET_FW_PROFILE2_PUBLIC) != 0);
  out[Key("allowed")] = flutter::EncodableValue(allowed);
  out[Key("blocked")] = flutter::EncodableValue(blocked);
  return out;
}

bool FixFirewall(HWND owner, bool include_public) {
  const std::wstring exe = ExePath();
  const std::wstring profile = include_public ? L"any" : L"private,domain";
  // cmd runs both commands even if the first finds nothing to delete. The
  // delete removes the block rules Windows adds when its first prompt was
  // cancelled; a block rule would otherwise beat any allow rule.
  const std::wstring params =
      L"/c \"netsh advfirewall firewall delete rule name=all program=\"" + exe +
      L"\" & netsh advfirewall firewall add rule name=\"Hyperlane\" dir=in action=allow"
      L" enable=yes profile=" + profile + L" program=\"" + exe + L"\"\"";

  SHELLEXECUTEINFOW info = {};
  info.cbSize = sizeof(info);
  info.hwnd = owner;
  info.lpVerb = L"runas";
  info.lpFile = L"cmd.exe";
  info.lpParameters = params.c_str();
  info.nShow = SW_HIDE;
  return ShellExecuteExW(&info) == TRUE;
}

}  // namespace hyperlane

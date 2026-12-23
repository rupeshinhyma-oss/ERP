/**
 * Ecosystem Switcher Dropdown for ERP Dashboard (ERP_Main) Topbar.
 *
 * Matches the exact design, styling, and seamless cross-ERP switching
 * from Yinglima ERP and Inhyma ERP.
 */

import { useEffect, useRef, useState } from "react";
import { fetchLanding, getEcosystemErps, planSwitch, warmPeerServices, type Landing } from "@/lib/ssoBridge";
import { Auth } from "@/lib/auth";
import { useGlobalSession } from "@/lib/session";

interface EcosystemSwitcherProps {
  currentKey?: string;
  organizationName?: string;
}

// Circuit-break/cache peer public-name probes per apiUrl so offline spokes aren't hammered on every mount (AUD-013)
const PEER_PROBE_COOLDOWN_MS = 5 * 60 * 1000;
const peerProbeTimestamps = new Map<string, number>();

export function EcosystemSwitcher({ currentKey = "control-plane", organizationName }: EcosystemSwitcherProps) {
  const { userType, memberships } = useGlobalSession();
  const [open, setOpen] = useState(false);
  const [landing, setLanding] = useState<Landing | null>(null);
  const [switchError, setSwitchError] = useState<string | null>(null);
  const [switching, setSwitching] = useState(false);
  const dropdownRef = useRef<HTMLDivElement>(null);

  const ecosystemErps = getEcosystemErps(landing);
  const currentErp = ecosystemErps.find((erp) => erp.key === currentKey);
  const displayName =
    organizationName ||
    (currentKey === "control-plane"
      ? "ERP Dashboard"
      : (currentErp ? currentErp.name : "ERP Dashboard"));

  // Dynamic peer ERP company names resolved from ERP Settings
  const [peerNames, setPeerNames] = useState<Record<string, string>>(() => {
    const initial: Record<string, string> = {};
    for (const erp of getEcosystemErps()) {
      if (erp.key === currentKey) {
        initial[erp.key] = displayName;
      } else if (erp.key === "control-plane") {
        initial[erp.key] = "ERP Dashboard";
      } else {
        const cached = localStorage.getItem(`erp_peer_name_${erp.key}`);
        initial[erp.key] = cached || erp.name;
      }
    }
    return initial;
  });

  useEffect(() => {
    let cancelled = false;
    fetchLanding()
      .then((liveLanding) => {
        if (!cancelled && liveLanding) {
          setLanding(liveLanding);
        }
      })
      .catch(() => {
        /* fallback to .env configuration */
      });
    return () => {
      cancelled = true;
    };
  }, [currentKey]);

  useEffect(() => {
    let cancelled = false;
    const now = Date.now();
    getEcosystemErps(landing).forEach(async (erp) => {
      if (erp.key === currentKey || erp.key === "control-plane" || !erp.apiUrl) return;
      const lastAttempt = peerProbeTimestamps.get(erp.apiUrl) ?? 0;
      if (now - lastAttempt < PEER_PROBE_COOLDOWN_MS) return;
      peerProbeTimestamps.set(erp.apiUrl, now);

      const controller = typeof AbortController !== "undefined" ? new AbortController() : null;
      const timer = controller ? setTimeout(() => controller.abort(), 3000) : null;
      try {
        const resp = await fetch(`${erp.apiUrl}/organizations/public`, { signal: controller?.signal });
        if (resp.ok) {
          const body = await resp.json();
          const compName = body?.data?.company_name;
          if (compName && !cancelled) {
            localStorage.setItem(`erp_peer_name_${erp.key}`, compName);
            setPeerNames((prev) => ({ ...prev, [erp.key]: compName }));
          }
        }
      } catch {
        /* peer may be offline; cooldown prevents hammering while retaining cached name */
      } finally {
        if (timer) clearTimeout(timer);
      }
    });
    return () => {
      cancelled = true;
    };
  }, [currentKey, landing]);

  useEffect(() => {
    function handleClickOutside(e: MouseEvent) {
      if (dropdownRef.current && !dropdownRef.current.contains(e.target as Node)) {
        setOpen(false);
      }
    }
    if (open) {
      document.addEventListener("mousedown", handleClickOutside);
    }
    return () => {
      document.removeEventListener("mousedown", handleClickOutside);
    };
  }, [open]);

  const isSuperAdmin = userType === "platform_admin";
  const activeMemberships = (memberships || []).filter((m) => m.status === "ACTIVE");
  const allowedKeys = isSuperAdmin
    ? ["*"]
    : activeMemberships.map((m) => (m.erp_key || m.erp_name || "").toLowerCase()).filter(Boolean);

  // Wake sleeping services while the person is choosing, and forget an old error when the menu is reopened.
  useEffect(() => {
    if (open) {
      setSwitchError(null);
      warmPeerServices(landing);
    }
  }, [open, landing]);

  const handleSwitch = async (hostUrl: string) => {
    if (switching) return;
    setSwitchError(null);
    setSwitching(true);
    try {
      const plan = await planSwitch(hostUrl);
      if (!plan.ok) {
        setSwitchError(plan.message);
        if (plan.sessionEnded) {
          Auth.clear();
          setTimeout(() => window.location.assign("/login"), 1200);
        }
        return;
      }
      setOpen(false);
      window.location.href = plan.url;
    } catch (err) {
      console.error("Failed to prepare the switch:", err);
      setSwitchError("Could not switch right now. Please try again.");
    } finally {
      setSwitching(false);
    }
  };

  // Switch ERP is shown only when the user has more than one ACTIVE ERP membership (or is super admin)
  if (!isSuperAdmin && activeMemberships.length <= 1) {
    return null;
  }

  return (
    <div style={{ position: "relative" }} ref={dropdownRef}>
      <button
        type="button"
        onClick={() => setOpen((prev) => !prev)}
        style={{
          display: "flex",
          alignItems: "center",
          gap: "6px",
          padding: "5px 12px",
          fontSize: "13px",
          fontWeight: 600,
          color: open ? "#1d4ed8" : "#334155",
          background: open ? "#eff6ff" : "#f1f5f9",
          border: open ? "1px solid #bfdbfe" : "1px solid #e2e8f0",
          borderRadius: "6px",
          cursor: "pointer",
          transition: "all 0.15s ease",
          whiteSpace: "nowrap",
        }}
        title={`Current: ${displayName}. Switch ERP Application or Return to ERP Dashboard`}
        id="header-erp-switcher-btn"
      >
        <svg
          width="15"
          height="15"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="2"
          strokeLinecap="round"
          strokeLinejoin="round"
          style={{ color: "#0284c7" }}
        >
          <polygon points="12 2 2 7 12 12 22 7 12 2" />
          <polyline points="2 17 12 22 22 17" />
          <polyline points="2 12 12 17 22 12" />
        </svg>
        <span>{displayName}</span>
        <svg
          width="12"
          height="12"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="2.5"
          style={{ transform: open ? "rotate(180deg)" : "none", transition: "transform 0.15s ease" }}
        >
          <polyline points="6 9 12 15 18 9" />
        </svg>
      </button>

      {open && (
        <div
          style={{
            position: "absolute",
            right: 0,
            top: "38px",
            width: "280px",
            background: "#ffffff",
            borderRadius: "8px",
            boxShadow: "0 10px 25px -5px rgba(0, 0, 0, 0.1), 0 8px 10px -6px rgba(0, 0, 0, 0.1)",
            border: "1px solid #e2e8f0",
            zIndex: 99999,
            overflow: "hidden",
            padding: "6px",
          }}
        >
          {switchError && (
            <div
              role="alert"
              style={{ margin: "4px 4px 8px", padding: "8px 10px", fontSize: "12px", color: "#991b1b", background: "#fef2f2", border: "1px solid #fecaca", borderRadius: "6px" }}
            >
              {switchError}
            </div>
          )}
          <div
            style={{
              padding: "8px 10px 6px",
              fontSize: "11px",
              fontWeight: 700,
              textTransform: "uppercase",
              letterSpacing: "0.5px",
              color: "#64748b",
              borderBottom: "1px solid #f1f5f9",
              marginBottom: "4px",
            }}
          >
            Connected Fleet Applications
          </div>

          {ecosystemErps.filter((erp) => {
            if (isSuperAdmin) return true;
            if (erp.key === "control-plane") return true;
            return allowedKeys.some((k) => k === erp.key.toLowerCase() || (erp.name && k === erp.name.toLowerCase()));
          }).map((erp) => {
            const isCurrent = erp.key === currentKey;
            return (
              <button
                key={erp.key}
                type="button"
                onClick={() => !isCurrent && handleSwitch(erp.hostUrl)}
                disabled={isCurrent}
                style={{
                  width: "100%",
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  padding: "8px 10px",
                  borderRadius: "6px",
                  border: "none",
                  background: isCurrent ? "#f8fafc" : "transparent",
                  color: isCurrent ? "#94a3b8" : "#1e293b",
                  cursor: isCurrent ? "default" : "pointer",
                  textAlign: "left",
                  transition: "background 0.15s ease",
                }}
                onMouseEnter={(e) => {
                  if (!isCurrent) (e.currentTarget as HTMLElement).style.background = "#eff6ff";
                }}
                onMouseLeave={(e) => {
                  if (!isCurrent) (e.currentTarget as HTMLElement).style.background = "transparent";
                }}
              >
                <div>
                  <div style={{ fontSize: "13px", fontWeight: isCurrent ? 600 : 700 }}>
                    {isCurrent ? displayName : (peerNames[erp.key] || erp.name)}
                  </div>
                  <div style={{ fontSize: "11px", color: "#64748b", fontFamily: "monospace" }}>
                    {erp.hostUrl.replace(/^https?:\/\//, "")}
                  </div>
                </div>
                {isCurrent ? (
                  <span
                    style={{
                      fontSize: "10px",
                      fontWeight: 700,
                      background: "#e2e8f0",
                      color: "#475569",
                      padding: "2px 6px",
                      borderRadius: "4px",
                    }}
                  >
                    Current
                  </span>
                ) : (
                  <span
                    style={{
                      fontSize: "10px",
                      fontWeight: 700,
                      background: "#e0f2fe",
                      color: "#0369a1",
                      padding: "2px 6px",
                      borderRadius: "4px",
                    }}
                  >
                    Switch ↗
                  </span>
                )}
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}

export default EcosystemSwitcher;

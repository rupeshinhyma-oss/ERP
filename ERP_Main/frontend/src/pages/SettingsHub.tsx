/**
 * Settings Hub Page for ERP_Main Control Plane (AUD-009).
 *
 * Displays live, read-only control-plane runtime configuration fetched from
 * GET /api/v1/global/settings so operators see truthful deployment values
 * rather than unpersisted local form state.
 */

import { useEffect, useState } from "react";
import { apiGet } from "@/lib/api";
import { AppShell } from "@/components/AppShell";
import { Banner, LoadingSpinner } from "@/components/ui";

interface RuntimeSettings {
  read_only: boolean;
  managed_by: string;
  app_name: string;
  app_version: string;
  environment: string;
  api_v1_prefix: string;
  federation_issuer: string;
  platform_access_token_expire_minutes: number;
  global_access_token_expire_minutes: number;
  global_refresh_token_expire_days: number;
  ecosystem_session_revalidate_ttl_seconds: number;
  global_self_registration_enabled: boolean;
  cors_allowed_origins: string[];
}

export function SettingsHub() {
  const [settings, setSettings] = useState<RuntimeSettings | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError(null);
    apiGet<RuntimeSettings>("/global/settings")
      .then((data) => {
        if (!cancelled) setSettings(data);
      })
      .catch((err) => {
        if (!cancelled) setError(err);
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  return (
    <AppShell activeKey="settings-general" pageTitle="System Settings">
      <Banner error={error} />

      <div className="card" style={{ padding: "24px", maxWidth: "740px" }}>
        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            alignItems: "center",
            gap: "12px",
            marginBottom: "8px",
          }}
        >
          <h3 style={{ fontSize: "16px", fontWeight: 600, margin: 0 }}>
            Runtime Platform Configuration
          </h3>
          <span className="badge badge-info">Read-Only</span>
        </div>
        <p style={{ fontSize: "13px", color: "var(--color-muted)", marginTop: 0, marginBottom: "20px" }}>
          Control-plane settings are managed via deployment environment variables and are shown below for verification.
        </p>

        {loading ? (
          <LoadingSpinner text="Loading live runtime configuration..." />
        ) : !settings ? (
          <div style={{ fontSize: "13px", color: "var(--color-muted)" }}>
            Runtime configuration could not be loaded.
          </div>
        ) : (
          <div style={{ display: "grid", gridTemplateColumns: "1fr 1fr", gap: "16px" }}>
            <div>
              <div className="form-label">Application Name</div>
              <div style={{ fontWeight: 600, fontSize: "14px" }}>{settings.app_name}</div>
            </div>
            <div>
              <div className="form-label">Version</div>
              <div style={{ fontWeight: 600, fontSize: "14px" }}>v{settings.app_version}</div>
            </div>
            <div>
              <div className="form-label">Environment</div>
              <div style={{ fontWeight: 600, fontSize: "14px", textTransform: "uppercase" }}>
                {settings.environment}
              </div>
            </div>
            <div>
              <div className="form-label">Federation Issuer</div>
              <div style={{ fontFamily: "monospace", fontSize: "13px" }}>
                {settings.federation_issuer || "—"}
              </div>
            </div>
            <div>
              <div className="form-label">Platform Admin Token TTL</div>
              <div style={{ fontWeight: 600, fontSize: "14px" }}>
                {settings.platform_access_token_expire_minutes} minutes
              </div>
            </div>
            <div>
              <div className="form-label">Global User Token TTL</div>
              <div style={{ fontWeight: 600, fontSize: "14px" }}>
                {settings.global_access_token_expire_minutes} minutes (refresh: {settings.global_refresh_token_expire_days}d)
              </div>
            </div>
            <div>
              <div className="form-label">Session Revalidation TTL</div>
              <div style={{ fontWeight: 600, fontSize: "14px" }}>
                {settings.ecosystem_session_revalidate_ttl_seconds} seconds
              </div>
            </div>
            <div>
              <div className="form-label">Public Self-Registration</div>
              <div style={{ fontWeight: 600, fontSize: "14px" }}>
                {settings.global_self_registration_enabled ? "Enabled" : "Disabled"}
              </div>
            </div>
            <div style={{ gridColumn: "1 / -1" }}>
              <div className="form-label">Allowed CORS Origins</div>
              <div style={{ fontFamily: "monospace", fontSize: "12px", color: "var(--color-text-secondary)" }}>
                {settings.cors_allowed_origins.length > 0
                  ? settings.cors_allowed_origins.join(", ")
                  : "Default configured local origins"}
              </div>
            </div>
          </div>
        )}
      </div>
    </AppShell>
  );
}

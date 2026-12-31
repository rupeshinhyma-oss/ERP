interface OvertimeSettingsPanelProps {
  policyForm: {
    shift_start_time: string;
    shift_end_time: string;
    enable_overtime: boolean;
    overtime_after_minutes: number;
    overtime_multiplier: number;
    weekend_overtime: boolean;
    holiday_overtime: boolean;
  };
  setPolicyForm: (patch: Record<string, any>) => void;
  onSave: () => Promise<void> | void;
  saving: boolean;
  canConfigure: boolean;
}

function addMinutesToTimeLabel(hhmm: string, extraMins: number): string {
  const parts = (hhmm || "19:00").split(":");
  const h = parseInt(parts[0] || "19", 10);
  const m = parseInt(parts[1] || "0", 10);
  const total = ((h * 60 + m + extraMins) % (24 * 60) + 24 * 60) % (24 * 60);
  const outH = Math.floor(total / 60);
  const outM = total % 60;
  const suffix = outH >= 12 ? "PM" : "AM";
  const dispH = outH % 12 || 12;
  return `${dispH}:${String(outM).padStart(2, "0")} ${suffix}`;
}

export function OvertimeSettingsPanel({
  policyForm,
  setPolicyForm,
  onSave,
  saving,
  canConfigure,
}: OvertimeSettingsPanelProps) {
  const otStart = addMinutesToTimeLabel(policyForm.shift_end_time, policyForm.overtime_after_minutes || 0);
  const exampleExit = addMinutesToTimeLabel(policyForm.shift_end_time, (policyForm.overtime_after_minutes || 0) + 60);

  return (
    <div className="card" data-testid="overtime-settings-panel">
      <div className="card-header" style={{ display: "flex", justifyContent: "space-between", alignItems: "flex-start", gap: "12px", flexWrap: "wrap" }}>
        <div>
          <h2 className="hrms-section-title">Overtime Calculation Rules</h2>
          <div className="hrms-section-desc">
            Configure after how many extra minutes beyond shift hours overtime starts counting. Overtime visibility on attendance dates &amp; reports is restricted by the <code>hrms.attendance.overtime.view</code> permission (Admin, Approvers, and Attendance Configurers by default).
          </div>
        </div>
        {canConfigure && (
          <button
            type="button"
            className="btn btn-primary"
            onClick={onSave}
            disabled={saving}
            data-testid="save-overtime-btn"
          >
            {saving ? "Saving..." : "Save Overtime Rules"}
          </button>
        )}
      </div>

      <div style={{ padding: "20px", display: "flex", flexDirection: "column", gap: "18px" }}>
        <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(220px, 1fr))", gap: "16px", alignItems: "center" }}>
          <div className="hrms-field-group">
            <label className="hrms-field-label">Enable Overtime Calculation</label>
            <label className="hrms-switch">
              <input
                type="checkbox"
                checked={policyForm.enable_overtime}
                disabled={!canConfigure}
                onChange={(e) => setPolicyForm({ enable_overtime: e.target.checked })}
                data-testid="enable-overtime-toggle"
              />
              <span className="hrms-switch-slider" />
            </label>
          </div>

          <div className="hrms-field-group">
            <label className="hrms-field-label">Calculate OT After Extra Minutes</label>
            <input
              type="number"
              className="hrms-field-input"
              min={0}
              max={480}
              value={policyForm.overtime_after_minutes}
              disabled={!canConfigure || !policyForm.enable_overtime}
              onChange={(e) =>
                setPolicyForm({ overtime_after_minutes: Math.max(0, Math.min(480, Number(e.target.value || 0))) })
              }
              data-testid="overtime-after-minutes-input"
            />
          </div>

          <div className="hrms-field-group">
            <label className="hrms-field-label">Overtime Rate Multiplier</label>
            <input
              type="number"
              className="hrms-field-input"
              min={1}
              max={5}
              step={0.25}
              value={policyForm.overtime_multiplier}
              disabled={!canConfigure || !policyForm.enable_overtime}
              onChange={(e) =>
                setPolicyForm({ overtime_multiplier: Math.max(1, Math.min(5, Number(e.target.value || 1.5))) })
              }
              data-testid="overtime-multiplier-input"
            />
          </div>

          <div className="hrms-field-group">
            <label className="hrms-field-label">Weekend Work Counts as OT</label>
            <label className="hrms-switch">
              <input
                type="checkbox"
                checked={policyForm.weekend_overtime}
                disabled={!canConfigure || !policyForm.enable_overtime}
                onChange={(e) => setPolicyForm({ weekend_overtime: e.target.checked })}
              />
              <span className="hrms-switch-slider" />
            </label>
          </div>

          <div className="hrms-field-group">
            <label className="hrms-field-label">Holiday Work Counts as OT</label>
            <label className="hrms-switch">
              <input
                type="checkbox"
                checked={policyForm.holiday_overtime}
                disabled={!canConfigure || !policyForm.enable_overtime}
                onChange={(e) => setPolicyForm({ holiday_overtime: e.target.checked })}
              />
              <span className="hrms-switch-slider" />
            </label>
          </div>
        </div>

        <div
          style={{
            padding: "12px 16px",
            borderRadius: "8px",
            background: policyForm.enable_overtime ? "#eff6ff" : "#f8fafc",
            border: `1px solid ${policyForm.enable_overtime ? "#bfdbfe" : "#e2e8f0"}`,
            color: policyForm.enable_overtime ? "#1e3a8a" : "#475569",
            fontSize: "13px",
          }}
        >
          {policyForm.enable_overtime ? (
            <>
              <strong>Live Example:</strong> Shift ends at <strong>{addMinutesToTimeLabel(policyForm.shift_end_time, 0)}</strong>. With threshold <strong>{policyForm.overtime_after_minutes} min</strong>, overtime starts counting after <strong>{otStart}</strong>. Leaving at <strong>{exampleExit}</strong> logs <strong>1h 00m OT</strong> (×{policyForm.overtime_multiplier}).
            </>
          ) : (
            <>Overtime calculation is currently <strong>disabled</strong>. Toggle it ON above to start computing daily overtime on attendance dates and reports.</>
          )}
        </div>
      </div>
    </div>
  );
}

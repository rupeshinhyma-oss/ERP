import { describe, it, expect, vi } from "vitest";
import { render, screen, fireEvent } from "@testing-library/react";
import { Modal } from "@/components/ui";

describe("Wave 6 ERP_Main UI Polish (AUD-014a)", () => {
  it("closes unlocked Modal when Escape key is pressed", () => {
    const onClose = vi.fn();
    render(
      <Modal open={true} onClose={onClose} title="Create Global User">
        <div>Form body</div>
      </Modal>
    );

    expect(screen.getByText("Create Global User")).toBeTruthy();
    fireEvent.keyDown(window, { key: "Escape" });
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("does NOT close locked Modal when Escape key is pressed", () => {
    const onClose = vi.fn();
    render(
      <Modal open={true} locked={true} onClose={onClose} title="Saving...">
        <div>Locked body</div>
      </Modal>
    );

    fireEvent.keyDown(window, { key: "Escape" });
    expect(onClose).not.toHaveBeenCalled();
  });
});

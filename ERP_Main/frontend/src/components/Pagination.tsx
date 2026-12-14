/**
 * Flexible, responsive pagination: page-size selector (20/25/50/100),
 * windowed page numbers with ellipses, and Previous/Next.
 */

import type { PaginationMeta } from "@/types";

export interface PaginationProps {
  pagination?: PaginationMeta;
  pageSize?: number;
  pageSizeOptions?: number[];
  onPageChange: (page: number) => void;
  onPageSizeChange?: (size: number) => void;
}

function getPageNumbers(current: number, total: number): (number | "...")[] {
  if (total <= 7) {
    return Array.from({ length: total }, (_, i) => i + 1);
  }
  const pages: (number | "...")[] = [1];
  if (current > 3) pages.push("...");

  const start = Math.max(2, current - 1);
  const end = Math.min(total - 1, current + 1);

  for (let i = start; i <= end; i++) {
    if (i > 1 && i < total) pages.push(i);
  }

  if (current < total - 2) pages.push("...");
  pages.push(total);
  return pages;
}

export function Pagination({
  pagination,
  pageSize = 20,
  pageSizeOptions = [10, 20, 50, 100],
  onPageChange,
  onPageSizeChange,
}: PaginationProps) {
  if (!pagination) return null;

  const currentPage = pagination.current_page || 1;
  const totalPages = pagination.total_pages || 1;
  const totalRecords = pagination.total_records ?? pagination.total_items ?? 0;
  const effectivePageSize = pageSize || pagination.page_size || 20;
  const sizeChoices = pageSizeOptions.includes(effectivePageSize)
    ? pageSizeOptions
    : [...pageSizeOptions, effectivePageSize].sort((a, b) => a - b);

  const startItem = totalRecords > 0 ? (currentPage - 1) * effectivePageSize + 1 : 0;
  const endItem = Math.min(currentPage * effectivePageSize, totalRecords);

  const hasPrevious = pagination.has_previous ?? currentPage > 1;
  const hasNext = pagination.has_next ?? currentPage < totalPages;

  const pageNumbers = getPageNumbers(currentPage, totalPages);

  return (
    <div
      style={{
        display: "flex",
        alignItems: "center",
        justifyContent: "space-between",
        flexWrap: "wrap",
        gap: "12px",
        width: "100%",
        marginTop: "16px",
        paddingTop: "12px",
        borderTop: "1px solid var(--color-border, #e2e8f0)",
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: "14px", flexWrap: "wrap" }}>
        <span className="muted" style={{ fontSize: "13px", color: "var(--color-muted, #64748b)" }}>
          Showing{" "}
          <strong>
            {startItem}–{endItem}
          </strong>{" "}
          of <strong>{totalRecords}</strong> total (Page {currentPage} of {totalPages})
        </span>
        {onPageSizeChange && (
          <select
            aria-label="Rows per page"
            className="form-select"
            style={{ width: "auto", padding: "2px 8px", fontSize: "12px", height: "28px" }}
            value={effectivePageSize}
            onChange={(e) => onPageSizeChange(Number(e.target.value))}
          >
            {sizeChoices.map((size) => (
              <option key={size} value={size}>
                {size} / page
              </option>
            ))}
          </select>
        )}
      </div>

      <div style={{ display: "flex", alignItems: "center", gap: "4px", flexWrap: "wrap" }}>
        <button
          type="button"
          className="btn btn-sm prev-page-btn"
          disabled={!hasPrevious}
          onClick={() => onPageChange(currentPage - 1)}
        >
          Previous
        </button>
        {pageNumbers.map((item, index) =>
          item === "..." ? (
            <span
              key={`gap-${index}`}
              style={{ padding: "4px 6px", color: "var(--color-muted, #64748b)", fontSize: "13px" }}
            >
              ...
            </span>
          ) : (
            <button
              key={item}
              type="button"
              className={`btn btn-sm page-num-btn ${item === currentPage ? "btn-primary" : "btn-secondary"}`}
              disabled={item === currentPage}
              onClick={() => onPageChange(item)}
              style={
                item === currentPage
                  ? { fontWeight: 700, minWidth: "32px" }
                  : { minWidth: "32px" }
              }
            >
              {item}
            </button>
          )
        )}
        <button
          type="button"
          className="btn btn-sm next-page-btn"
          disabled={!hasNext}
          onClick={() => onPageChange(currentPage + 1)}
        >
          Next
        </button>
      </div>
    </div>
  );
}

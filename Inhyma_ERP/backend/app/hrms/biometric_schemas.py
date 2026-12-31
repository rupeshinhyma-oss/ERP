"""
Pydantic Schemas for HRMS Biometric Devices, Enrollments, and IN/OUT Punch Logs.
"""

from __future__ import annotations

import json
import math
import uuid
from datetime import date, datetime
from typing import Any, Literal

MAX_RAW_METADATA_BYTES = 4096

from pydantic import BaseModel, ConfigDict, Field, model_validator

BiometricVendor = Literal["GENERIC", "ZKTECO", "ESSL", "HIKVISION", "MATRIX", "SUPREMA"]
DeviceDirection = Literal["IN", "OUT", "BOTH"]
PunchDirection = Literal["IN", "OUT", "AUTO"]
AccessResult = Literal["GRANTED", "DENIED"]
VerificationMethod = Literal["FINGERPRINT", "FACE", "RFID", "PIN", "GPS", "MANUAL"]


# ---------------------------------------------------------------------------
# Biometric Device Schemas (Admin Setup)
# ---------------------------------------------------------------------------

class BiometricDeviceCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=150)
    serial_number: str = Field(..., min_length=1, max_length=120)
    vendor: BiometricVendor = "GENERIC"
    location_id: uuid.UUID | None = None
    direction: DeviceDirection = "BOTH"
    is_door_access: bool = True
    is_active: bool = True
    timezone: str = Field(default="Asia/Kolkata", max_length=64)
    notes: str | None = Field(default=None, max_length=1000)


class BiometricDeviceUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=150)
    vendor: BiometricVendor | None = None
    location_id: uuid.UUID | None = None
    direction: DeviceDirection | None = None
    is_door_access: bool | None = None
    is_active: bool | None = None
    timezone: str | None = Field(default=None, max_length=64)
    notes: str | None = Field(default=None, max_length=1000)


class BiometricDeviceStatusUpdate(BaseModel):
    is_active: bool


class BiometricDeviceRead(BaseModel):
    id: uuid.UUID
    name: str
    serial_number: str
    vendor: str
    location_id: uuid.UUID | None = None
    location_name: str | None = None
    direction: str
    is_door_access: bool
    is_active: bool
    timezone: str
    last_heartbeat_at: datetime | None = None
    last_sync_at: datetime | None = None
    is_online: bool = False
    enrollments_count: int = 0
    notes: str | None = None
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)


class BiometricDeviceWithCredentials(BiometricDeviceRead):
    """Returned ONCE on device creation or secret rotation."""

    api_key: str
    hmac_secret: str


# ---------------------------------------------------------------------------
# Employee Biometric Enrollment Schemas (No raw templates!)
# ---------------------------------------------------------------------------

class BiometricEnrollmentCreate(BaseModel):
    user_id: uuid.UUID
    device_id: uuid.UUID | None = None
    device_user_id: str = Field(..., min_length=1, max_length=100)
    rfid_card_no: str | None = Field(default=None, max_length=100)
    mobile_biometric_enabled: bool = True
    is_active: bool = True
    notes: str | None = Field(default=None, max_length=500)


class BiometricEnrollmentUpdate(BaseModel):
    device_user_id: str | None = Field(default=None, min_length=1, max_length=100)
    rfid_card_no: str | None = Field(default=None, max_length=100)
    mobile_biometric_enabled: bool | None = None
    is_active: bool | None = None
    notes: str | None = Field(default=None, max_length=500)


class EmployeeBiometricMachinesAssignPayload(BaseModel):
    """Sync all assigned biometric machines for an employee (mirrors location assignment)."""

    device_ids: list[uuid.UUID] = Field(default_factory=list)
    device_user_id: str | None = Field(default=None, max_length=100)
    rfid_card_no: str | None = Field(default=None, max_length=100)
    notes: str | None = Field(default=None, max_length=500)


class MyMachinePunchRequest(BaseModel):
    """Self-service biometric machine punch trigger (for PC testing / non-prod)."""

    device_id: uuid.UUID
    direction: PunchDirection = "AUTO"
    verification_method: VerificationMethod = "FINGERPRINT"


class SimulateDeviceEventRequest(BaseModel):
    """PC testing simulator: sends a real event through the biometric ingest pipeline."""

    user_id: uuid.UUID
    direction: PunchDirection = "AUTO"
    verification_method: VerificationMethod = "FINGERPRINT"
    access_result: AccessResult = "GRANTED"
    event_time: datetime | None = None
    denial_reason: str | None = Field(default=None, max_length=255)


class BiometricEnrollmentRead(BaseModel):
    id: uuid.UUID
    user_id: uuid.UUID
    employee_name: str
    employee_code: str | None = None
    device_id: uuid.UUID | None = None
    device_name: str | None = None
    device_user_id: str
    rfid_card_no: str | None = None
    mobile_biometric_enabled: bool
    is_active: bool
    notes: str | None = None
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)


# ---------------------------------------------------------------------------
# Hardware Device Event Batch Ingest Schemas (Vendor-Agnostic HTTPS JSON)
# ---------------------------------------------------------------------------

class DeviceEventItem(BaseModel):
    event_id: str = Field(..., min_length=1, max_length=150)
    device_user_id: str | None = Field(default=None, max_length=100)
    rfid_card_no: str | None = Field(default=None, max_length=100)
    event_time: datetime
    direction: PunchDirection = "AUTO"
    verification_method: VerificationMethod = "FINGERPRINT"
    access_result: AccessResult = "GRANTED"
    denial_reason: str | None = Field(default=None, max_length=255)
    raw_payload: dict[str, Any] | None = None

    @model_validator(mode="after")
    def validate_identifier(self) -> "DeviceEventItem":
        if not (self.device_user_id and self.device_user_id.strip()) and not (
            self.rfid_card_no and self.rfid_card_no.strip()
        ):
            raise ValueError("Each device event must supply device_user_id or rfid_card_no.")
        if self.raw_payload is not None:
            encoded_len = len(json.dumps(self.raw_payload, separators=(",", ":")).encode("utf-8"))
            if encoded_len > MAX_RAW_METADATA_BYTES:
                raise ValueError(f"raw_payload exceeds maximum allowed size ({MAX_RAW_METADATA_BYTES} bytes).")
        return self


class DeviceEventBatchRequest(BaseModel):
    events: list[DeviceEventItem] = Field(..., min_length=1, max_length=500)


class DeviceHeartbeatRequest(BaseModel):
    firmware_version: str | None = Field(default=None, max_length=100)
    buffered_events_count: int | None = Field(default=None, ge=0)
    metadata: dict[str, Any] | None = None

    @model_validator(mode="after")
    def validate_metadata_size(self) -> "DeviceHeartbeatRequest":
        if self.metadata is not None:
            encoded_len = len(json.dumps(self.metadata, separators=(",", ":")).encode("utf-8"))
            if encoded_len > MAX_RAW_METADATA_BYTES:
                raise ValueError(f"metadata exceeds maximum allowed size ({MAX_RAW_METADATA_BYTES} bytes).")
        return self


class DeviceEventIngestResult(BaseModel):
    accepted: int = 0
    duplicates_skipped: int = 0
    denied_logged: int = 0
    debounced: int = 0
    unmatched_users: int = 0
    affected_days: int = 0
    details: list[dict[str, Any]] = Field(default_factory=list)


# ---------------------------------------------------------------------------
# Mobile Fingerprint Testing Punch Schema
# ---------------------------------------------------------------------------

class MobileBiometricPunchRequest(BaseModel):
    direction: PunchDirection = "AUTO"
    verification_method: Literal["FINGERPRINT", "FACE"] = "FINGERPRINT"
    device_label: str | None = Field(default=None, max_length=120)
    # Optional audit-only GPS metadata (NOT geofence-enforced for biometric test punches)
    latitude: float | None = Field(default=None, ge=-90.0, le=90.0)
    longitude: float | None = Field(default=None, ge=-180.0, le=180.0)
    accuracy: float | None = Field(default=None, ge=0.0, le=5000.0)

    @model_validator(mode="after")
    def validate_optional_gps(self) -> "MobileBiometricPunchRequest":
        if (self.latitude is None) != (self.longitude is None):
            raise ValueError("Provide both latitude and longitude or omit both.")
        if self.latitude is not None and (
            not math.isfinite(self.latitude) or not math.isfinite(self.longitude or 0.0)
        ):
            raise ValueError("Latitude and longitude must be finite numbers.")
        if self.accuracy is not None and not math.isfinite(self.accuracy):
            raise ValueError("Accuracy must be a finite number.")
        return self


# ---------------------------------------------------------------------------
# Punch Logs & Paired IN/OUT Sessions Schemas
# ---------------------------------------------------------------------------

class PunchLogRead(BaseModel):
    id: uuid.UUID
    employee_id: uuid.UUID | None = None
    employee_name: str | None = None
    employee_code: str | None = None
    attendance_date: str
    event_time: datetime
    received_at: datetime
    direction: str
    resolved_direction: str | None = None
    source: str
    verification_method: str
    device_id: uuid.UUID | None = None
    device_name: str | None = None
    device_event_id: str | None = None
    device_user_id_raw: str | None = None
    access_result: str
    denial_reason: str | None = None
    location_id: uuid.UUID | None = None
    location_name: str | None = None
    latitude: float | None = None
    longitude: float | None = None
    accuracy_meters: float | None = None
    distance_meters: float | None = None
    clock_drift_seconds: int | None = None
    is_debounced: bool = False


class PunchSessionPairRead(BaseModel):
    in_time: datetime | None = None
    out_time: datetime | None = None
    duration_minutes: int = 0
    in_source: str | None = None
    out_source: str | None = None
    in_device_name: str | None = None
    out_device_name: str | None = None
    is_open: bool = False
    is_unpaired_out: bool = False


class DailyPunchTimelineRead(BaseModel):
    employee_id: uuid.UUID
    attendance_date: str
    first_in: datetime | None = None
    last_out: datetime | None = None
    total_inside_minutes: int = 0
    total_outside_minutes: int = 0
    span_minutes: int = 0
    punch_count: int = 0
    has_unpaired_punch: bool = False
    sessions: list[PunchSessionPairRead] = Field(default_factory=list)
    logs: list[PunchLogRead] = Field(default_factory=list)

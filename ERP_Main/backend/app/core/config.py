"""
ERP_Main Configuration.

All runtime configuration is centralized here, following the same pattern
as Yinglima_ERP's `app.core.config`: one `Settings` object, sourced from
environment variables (with a local `.env` for development), and nothing
else in the codebase reads `os.environ` directly.

Scope note (Phase 2 -> Phase 3 -> Phase 4)
--------------------------------------------
Phase 2 shipped the ERP Registry only, with no authentication at all.
Phase 3 added the control plane's first two security principals:
- Platform administrators (humans) -- `PLATFORM_JWT_SECRET_KEY` etc. below.
- ERP services (machines) -- service-credential hashing lives in
  `app.service_identity.security`, reusing `PLATFORM_JWT_SECRET_KEY`'s
  sibling constant only where noted; the credential SECRET itself is
  never stored, only its hash (see that module).
Phase 4 adds a THIRD, separate security principal -- Global Users (the
end-user identity that holds ERP Memberships) -- plus the federation
layer that issues them tokens Yinglima/Inhyma can verify. Four
independent signing domains now exist in this one process
(`PLATFORM_JWT_SECRET_KEY`, `SERVICE_CREDENTIAL_PEPPER`,
`GLOBAL_AUTH_JWT_SECRET_KEY`, and the RSA keypair(s) in
`app.federation`), deliberately never reused across each other, so a
token from one domain can never be replayed as valid in another.
Every secret-shaped field below follows Yinglima's own convention: a
clearly-fake `CHANGE-ME-IN-PRODUCTION` default so local dev works with
zero setup, paired with `validate_production_secrets()` refusing to boot
in production with that default still in place.
"""

from __future__ import annotations

from enum import Enum
from functools import lru_cache
from pathlib import Path

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class EnvironmentEnum(str, Enum):
    """Supported deployment environments (mirrors Yinglima_ERP's enum)."""

    LOCAL = "local"
    DEVELOPMENT = "development"
    STAGING = "staging"
    PRODUCTION = "production"
    TEST = "test"


class Settings(BaseSettings):
    """
    Strongly-typed ERP_Main settings, populated from environment variables
    and/or a `.env` file at the project root.
    """

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    # -------------------------------------------------------------------
    # Application metadata
    # -------------------------------------------------------------------
    APP_NAME: str = "ERP_Main - Global Control Plane"
    APP_VERSION: str = "0.1.0"
    ENVIRONMENT: EnvironmentEnum = EnvironmentEnum.LOCAL
    DEBUG: bool = False

    # -------------------------------------------------------------------
    # API
    # -------------------------------------------------------------------
    API_V1_PREFIX: str = "/api/v1"
    DOCS_URL: str | None = "/docs"
    REDOC_URL: str | None = "/redoc"
    OPENAPI_URL: str | None = "/openapi.json"

    # -------------------------------------------------------------------
    # Server & Service URLs
    # -------------------------------------------------------------------
    HOST: str = "0.0.0.0"
    PORT: int = 8000
    BACKEND_URL: str = ""
    FRONTEND_URL: str = ""
    YINGLIMA_FRONTEND_URL: str = ""
    INHYMA_FRONTEND_URL: str = ""
    YINGLIMA_API_URL: str = ""
    INHYMA_API_URL: str = ""

    # Mobile App (Flutter): versions served by GET /mobile/config (below MIN -> forced update).
    # Optional public API addresses for phones: MOBILE_INHYMA_API_URL / MOBILE_YINGLIMA_API_URL
    # (only needed when INHYMA_API_URL / YINGLIMA_API_URL point at a private/internal address).
    MOBILE_MIN_APP_VERSION: str = "1.0.0"
    MOBILE_LATEST_APP_VERSION: str = "1.0.0"
    MOBILE_INHYMA_API_URL: str = ""
    MOBILE_YINGLIMA_API_URL: str = ""

    def get_erp_frontend_url(self, erp_key: str) -> str:
        """
        Return the configured frontend dashboard URL for `erp_key` from `.env` / OS environment
        (`<KEY>_FRONTEND_URL`), normalized with `/dashboard`, or `""` when unset.
        """
        import os

        key_norm = (erp_key or "").strip().lower().replace("-", "_")
        candidates: list[str] = []
        if key_norm in ("yinglima", "yinglima_erp", "erp_02"):
            candidates.extend([self.YINGLIMA_FRONTEND_URL, os.environ.get("YINGLIMA_FRONTEND_URL", "")])
        elif key_norm in ("inhyma", "inhyma_erp", "erp_01"):
            candidates.extend([self.INHYMA_FRONTEND_URL, os.environ.get("INHYMA_FRONTEND_URL", "")])
        if key_norm:
            env_name = f"{key_norm.upper()}_FRONTEND_URL"
            candidates.extend([getattr(self, env_name, ""), os.environ.get(env_name, "")])

        for raw in candidates:
            cleaned = (raw or "").strip().rstrip("/")
            if cleaned:
                if cleaned.endswith("/dashboard"):
                    cleaned = cleaned[: -len("/dashboard")].rstrip("/")
                return f"{cleaned}/dashboard"
        return ""

    def get_erp_api_url(self, erp_key: str) -> str:
        """
        Return the configured internal API base origin for `erp_key` from `.env` / OS environment
        (`<KEY>_API_URL`), without trailing slash, or `""` when unset.
        """
        import os

        key_norm = (erp_key or "").strip().lower().replace("-", "_")
        candidates: list[str] = []
        if key_norm in ("yinglima", "yinglima_erp", "erp_02"):
            candidates.extend([self.YINGLIMA_API_URL, os.environ.get("YINGLIMA_API_URL", "")])
        elif key_norm in ("inhyma", "inhyma_erp", "erp_01"):
            candidates.extend([self.INHYMA_API_URL, os.environ.get("INHYMA_API_URL", "")])
        if key_norm:
            env_name = f"{key_norm.upper()}_API_URL"
            candidates.extend([getattr(self, env_name, ""), os.environ.get(env_name, "")])

        for raw in candidates:
            cleaned = (raw or "").strip().rstrip("/")
            if cleaned:
                if cleaned.endswith("/api/v1"):
                    cleaned = cleaned[: -len("/api/v1")].rstrip("/")
                return cleaned
        return ""

    # -------------------------------------------------------------------
    # Database
    #
    # ERP_Main owns its own database, entirely separate from Yinglima's
    # (or any other ERP's) database. Defaults to a local SQLite file so
    # the service is runnable/testable with zero external infrastructure;
    # production deployments must supply a real DATABASE_URL (Postgres),
    # exactly as Yinglima does.
    # -------------------------------------------------------------------
    DATABASE_URL: str = "sqlite+aiosqlite:///./erp_main.db"
    DATABASE_ECHO: bool = False
    DATABASE_POOL_SIZE: int = 10
    DATABASE_MAX_OVERFLOW: int = 10
    DATABASE_POOL_TIMEOUT_SECONDS: int = 30
    DATABASE_POOL_RECYCLE_SECONDS: int = 1800
    DATABASE_DISABLE_STATEMENT_CACHE: bool = True

    @field_validator("DATABASE_URL", mode="before")
    @classmethod
    def normalize_database_url(cls, v: str) -> str:
        if isinstance(v, str):
            v = v.strip().strip("'\"")
            if v.startswith("postgres://"):
                return "postgresql+asyncpg://" + v[len("postgres://"):]
            if v.startswith("postgresql://") and not v.startswith("postgresql+asyncpg://"):
                return "postgresql+asyncpg://" + v[len("postgresql://"):]
        return v

    @property
    def sync_database_url(self) -> str:
        """Return a synchronous (psycopg2) variant of DATABASE_URL for migrations."""
        url = str(self.DATABASE_URL).replace("postgresql+asyncpg://", "postgresql+psycopg2://")
        if url.startswith("sqlite+aiosqlite:///"):
            return url.replace("sqlite+aiosqlite:///", "sqlite:///")
        if "?ssl=" in url:
            url = url.replace("?ssl=", "?sslmode=")
        elif "&ssl=" in url:
            url = url.replace("&ssl=", "&sslmode=")
        return url

    # -------------------------------------------------------------------
    # CORS
    #
    # Step 53 of the Phase 3 brief: never wildcard CORS with credentials
    # in production. The default below is a concrete localhost origin
    # (not "*"), and CORS_ALLOW_CREDENTIALS is only meaningful alongside
    # a concrete origin list -- FastAPI/Starlette itself rejects
    # "*" + allow_credentials=True at the browser level, but we don't
    # rely on that alone: `validate_production_secrets()` also refuses to
    # boot in production with the literal "*" origin configured.
    # -------------------------------------------------------------------
    CORS_ALLOWED_ORIGINS: str = (
        ""
        ""
    )
    CORS_ALLOW_CREDENTIALS: bool = True
    ALLOW_LOCAL_URLS: bool = False

    @property
    def cors_allowed_origins_list(self) -> list[str]:
        """Parse the comma-separated CORS origins string into a list."""
        return [origin.strip() for origin in self.CORS_ALLOWED_ORIGINS.split(",") if origin.strip()]

    # -------------------------------------------------------------------
    # Platform Admin Authentication (Phase 3)
    #
    # Human control-plane administrators. Deliberately separate signing
    # secret from anything Yinglima/Inhyma use -- an ERP_Main token must
    # never be mistaken for, or verifiable as, a local ERP's JWT, and vice
    # versa. Session tokens are short-lived by design: this is an admin
    # console, not a high-traffic API, so a longer-lived refresh-token
    # dance (as Yinglima has) is intentionally NOT built here in Phase 3 --
    # a platform admin re-authenticating occasionally is an acceptable
    # trade-off for a much smaller attack surface. See
    # `app.platform_auth` for where this is consumed.
    # -------------------------------------------------------------------
    PLATFORM_JWT_SECRET_KEY: str = Field(
        default="CHANGE-ME-IN-PRODUCTION-platform-admin-secret",
        description="HMAC signing secret for platform-admin session tokens. MUST be overridden via env "
        "in every non-local environment.",
    )
    PLATFORM_JWT_ALGORITHM: str = "HS256"
    PLATFORM_JWT_ISSUER: str = "erp-main-control-plane"
    PLATFORM_ACCESS_TOKEN_EXPIRE_MINUTES: int = 30

    @field_validator("PLATFORM_ACCESS_TOKEN_EXPIRE_MINUTES", mode="after")
    @classmethod
    def _cap_platform_access_token_ttl(cls, v: int) -> int:
        # BUG-003 / BUG-012: Never mint multi-year access tokens even if a legacy .env had 5256000.
        if v <= 0 or v > 120:
            return 30
        return v

    # -------------------------------------------------------------------
    # Platform Bootstrap Admin Credentials
    # -------------------------------------------------------------------
    BOOTSTRAP_ADMIN_EMAIL: str = Field(
        default="admin@example.com",
        description="Bootstrap platform admin email address.",
    )
    BOOTSTRAP_ADMIN_PASSWORD: str = Field(
        default="ChangeMe!12345",
        description="Bootstrap platform admin password.",
    )
    BOOTSTRAP_ADMIN_NAME: str = Field(
        default="Super Admin",
        description="Bootstrap platform admin display name.",
    )
    # BUG-016: Unseeded fallback admin auth is OFF by default and strictly forbidden in production.
    ALLOW_UNSEEDED_DEV_ADMIN_FALLBACK: bool = Field(
        default=False,
        description="Development-only opt-in allowing bootstrap admin login on an unseeded DB. Always rejected in production.",
    )
    # BUG-003: Short-lived single-use signed code for POST /global/ecosystem-session/exchange.
    ECOSYSTEM_EXCHANGE_CODE_EXPIRE_SECONDS: int = 60
    ECOSYSTEM_SESSION_COOKIE_NAME: str = "ihm_eco_sid"

    # -------------------------------------------------------------------
    # ERP Service Identity / Credentials (Phase 3)
    #
    # Machine-to-machine authentication for ERP instances calling back
    # into ERP_Main (heartbeat, future local-user verification). The
    # credential SECRET is generated once, shown to the operator exactly
    # once at creation/rotation time, and never stored -- only its hash
    # (see `app.service_identity.security`). This pepper is mixed into
    # that hash so a stolen database dump alone can't be used to forge
    # valid credentials even if an attacker also guesses/brute-forces a
    # weak generated secret (defense in depth; the generated secrets
    # themselves are already high-entropy, see `generate_service_secret`).
    # -------------------------------------------------------------------
    SERVICE_CREDENTIAL_PEPPER: str = Field(
        default="CHANGE-ME-IN-PRODUCTION-service-credential-pepper",
        description="Server-side pepper mixed into ERP service credential hashing. MUST be overridden "
        "via env in every non-local environment, and MUST differ from PLATFORM_JWT_SECRET_KEY.",
    )

    # -------------------------------------------------------------------
    # Global User Authentication (Phase 4)
    #
    # Global Users (end users with ERP Memberships) authenticate directly
    # against ERP_Main using this password credential and signing secret --
    # entirely separate from PLATFORM_JWT_SECRET_KEY (admins) and from the
    # RSA federation keys (tokens issued TO Yinglima/Inhyma). A Global
    # User's session access token is only ever valid for calling ERP_Main
    # itself (e.g. "list my memberships"); it is never accepted by any ERP
    # -- that requires the separate federation exchange in `app.federation`.
    # -------------------------------------------------------------------
    GLOBAL_AUTH_JWT_SECRET_KEY: str = Field(
        default="CHANGE-ME-IN-PRODUCTION-global-auth-secret",
        description="HMAC signing secret for Global User session access tokens. MUST be overridden via "
        "env in every non-local environment, and MUST differ from every other secret in this Settings.",
    )
    GLOBAL_AUTH_JWT_ALGORITHM: str = "HS256"
    GLOBAL_AUTH_JWT_ISSUER: str = "erp-main-global-auth"
    GLOBAL_ACCESS_TOKEN_EXPIRE_MINUTES: int = 30
    # Central session (the session id shared by every ERP): 1 year.  Access tokens stay short and are renewed
    # silently through POST /global/auth/refresh while this session is live.
    GLOBAL_SESSION_MAX_LIFETIME_HOURS: int = 8760

    @field_validator("GLOBAL_SESSION_MAX_LIFETIME_HOURS", mode="after")
    @classmethod
    def _cap_global_session_lifetime(cls, v: int) -> int:
        # A login lasts at most 1 year (8760 h); a missing/zero/oversized value (e.g. a legacy 87600) means 1 year.
        if v <= 0 or v > 8760:
            return 8760
        return v

    @field_validator("GLOBAL_ACCESS_TOKEN_EXPIRE_MINUTES", mode="after")
    @classmethod
    def _cap_global_access_token_ttl(cls, v: int) -> int:
        # BUG-003 / BUG-012: Keep access tokens short-lived separate from session lifetime.
        if v <= 0 or v > 120:
            return 30
        return v

    # Password policy (Phase 4 Step 10) -- identical shape to Yinglima's
    # own `PASSWORD_*`/`MAX_FAILED_LOGIN_ATTEMPTS`/`ACCOUNT_LOCK_MINUTES`
    # settings, applied here to the separate global credential.
    GLOBAL_PASSWORD_MIN_LENGTH: int = 10
    GLOBAL_PASSWORD_REQUIRE_UPPERCASE: bool = True
    GLOBAL_PASSWORD_REQUIRE_LOWERCASE: bool = True
    GLOBAL_PASSWORD_REQUIRE_DIGIT: bool = True
    GLOBAL_PASSWORD_REQUIRE_SPECIAL: bool = True
    GLOBAL_MAX_FAILED_LOGIN_ATTEMPTS: int = 5
    GLOBAL_ACCOUNT_LOCK_MINUTES: int = 15

    # Password reset (Phase 4 Step 43): short-lived, single-use tokens.
    GLOBAL_PASSWORD_RESET_TOKEN_EXPIRE_MINUTES: int = 30

    # Login rate limiting (Phase 4 Step 42) -- same shape as Yinglima's
    # own `LOGIN_RATE_LIMIT_*`, reused here rather than inventing a
    # second mechanism, per that step's explicit instruction.
    GLOBAL_LOGIN_RATE_LIMIT_MAX_ATTEMPTS: int = 10
    GLOBAL_LOGIN_RATE_LIMIT_WINDOW_SECONDS: int = 300

    # -------------------------------------------------------------------
    # Federation / OIDC (Phase 4)
    #
    # ERP_Main acts as the OIDC-flavored Identity Provider / Authorization
    # Server (Step 3); Yinglima/Inhyma act as Relying Parties. Tokens are
    # signed with RSA (RS256) so ERPs only ever need the PUBLIC half
    # (via JWKS) -- the private key never leaves ERP_Main (Step 5).
    # -------------------------------------------------------------------
    FEDERATION_ISSUER: str = Field(
        default="",
        description="This ERP_Main instance's OIDC issuer URL. Must exactly match what ERPs are "
        "configured to expect as `iss` -- see app.federation.",
    )
    FEDERATION_AUTHORIZATION_CODE_EXPIRE_SECONDS: int = 60
    FEDERATION_ID_TOKEN_EXPIRE_MINUTES: int = 5
    FEDERATION_SIGNING_KEY_DIR: str = Field(
        default="./federation_keys",
        description="Directory where RSA signing keypairs are persisted (Phase 4 Step 5/6). Contains "
        "PRIVATE key material -- must never be committed to source control or served publicly. Only "
        "the public half is ever exposed, via /api/v1/.well-known/jwks.json.",
    )
    FEDERATION_CLIENT_SECRET_PEPPER: str = Field(
        default="CHANGE-ME-IN-PRODUCTION-federation-client-secret-pepper",
        description="Server-side pepper mixed into FederationClient.client_secret hashing. MUST be "
        "overridden via env in every non-local environment, and MUST differ from every other secret "
        "in this Settings.",
    )

    # -------------------------------------------------------------------
    # Feature Flags (Phase 4 Step 67) -- centralized here, not scattered.
    # -------------------------------------------------------------------
    GLOBAL_AUTH_ENABLED: bool = True
    # Central user ownership: only ERP_Main administrators create users.  Public
    # self-registration lets anyone pre-register an email address (blocking the
    # admin from creating that person later) so it is OFF unless explicitly enabled.
    GLOBAL_SELF_REGISTRATION_ENABLED: bool = False
    # Scale: with thousands of users, every open tab polls its central session.  A validated session is
    # trusted for this many seconds before the database is consulted again (0 = always re-check).
    ECOSYSTEM_SESSION_REVALIDATE_TTL_SECONDS: float = 10.0
    # Upper bound on cached central sessions held in memory (expired/revoked ones are pruned first).
    ECOSYSTEM_SESSION_STORE_MAX: int = 20000
    FEDERATION_ENABLED: bool = True
    YINGLIMA_SSO_ENABLED: bool = True
    INHYMA_SSO_ENABLED: bool = True

    # Reporting and partner service auth
    FEDERATION_SERVICE_CREDENTIAL: str = Field(
        default="CHANGE-ME-IN-PRODUCTION-erp-main-service-credential",
        description="Shared service credential used to call partner ERP internal endpoints.",
    )
    # Phase 9: Explicit Spoke Service Credentials & Rotation
    ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL: str = Field(
        default="",
        description="Explicit service credential sent by ERP_Main when calling Yinglima ERP.",
    )
    ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL_PREVIOUS: str | None = Field(
        default=None,
        description="Previous service credential for Yinglima ERP during rotation windows.",
    )
    ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL: str = Field(
        default="",
        description="Explicit service credential sent by ERP_Main when calling Inhyma ERP.",
    )
    ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL_PREVIOUS: str | None = Field(
        default=None,
        description="Previous service credential for Inhyma ERP during rotation windows.",
    )

    def get_service_credential_for_erp(self, erp_key: str) -> str:
        """
        Return the primary service credential to use when calling the given ERP.
        Prefers spoke-specific configuration, falling back to FEDERATION_SERVICE_CREDENTIAL
        for backward compatibility if configured.
        """
        key_norm = (erp_key or "").strip().lower().replace("-", "_")
        if key_norm in ("yinglima", "yinglima_erp", "erp_02"):
            cred = self.ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL
            if cred and "CHANGE-ME" not in cred:
                return cred
        elif key_norm in ("inhyma", "inhyma_erp", "erp_01"):
            cred = self.ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL
            if cred and "CHANGE-ME" not in cred:
                return cred

        # Backward compatibility fallback
        fallback = self.FEDERATION_SERVICE_CREDENTIAL
        if fallback and "CHANGE-ME" not in fallback:
            return fallback

        return ""

    def get_accepted_service_credentials_for_erp(self, erp_key: str) -> list[str]:
        """
        Every credential ERP_Main accepts FROM the given ERP (inbound calls such as session verification).

        * the ERP's own credential (ERP_MAIN_TO_<ERP>_SERVICE_CREDENTIAL) and its _PREVIOUS value, so a rotation
          never locks an ERP out while the two sides are updated one after the other;
        * the shared FEDERATION_SERVICE_CREDENTIAL only when that ERP has no credential of its own (backward
          compatibility) -- once an ERP has its own credential, the shared one cannot be used to act as that ERP.
        Placeholders containing CHANGE-ME are never accepted.
        """
        key_norm = (erp_key or "").strip().lower().replace("-", "_")
        specific: list[str | None] = []
        if key_norm in ("yinglima", "yinglima_erp", "erp_02"):
            specific = [self.ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL, self.ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL_PREVIOUS]
        elif key_norm in ("inhyma", "inhyma_erp", "erp_01"):
            specific = [self.ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL, self.ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL_PREVIOUS]

        def usable(value: str | None) -> bool:
            return bool(value and value.strip() and "CHANGE-ME" not in value)

        accepted: list[str] = []
        # The credential ERP_Main itself uses toward this ERP follows the same rule (the ERP's own credential, or the
        # shared one only when it has none), so it is always accepted.
        primary = self.get_service_credential_for_erp(erp_key)
        if usable(primary):
            accepted.append(primary.strip())
        for value in specific:
            if usable(value) and value.strip() not in accepted:
                accepted.append(value.strip())
        has_own = any(usable(v) for v in specific)
        shared = (self.FEDERATION_SERVICE_CREDENTIAL or "").strip()
        if not has_own and usable(shared) and shared not in accepted:
            accepted.append(shared)
        return accepted

    REPORT_EXPORT_DIR: str = Field(
        default="./app/reporting/exports",
        description="Filesystem directory for generated report export files.",
    )

    # -------------------------------------------------------------------
    # Background Provisioning Reconciliation & Recovery (Phase 8)
    # -------------------------------------------------------------------
    PROVISIONING_RECONCILIATION_ENABLED: bool = True
    PROVISIONING_RECONCILIATION_INTERVAL_SECONDS: float = 15.0
    PROVISIONING_RECONCILIATION_BATCH_SIZE: int = 25
    PROVISIONING_LEASE_DURATION_SECONDS: int = 60
    PROVISIONING_MAX_RETRIES: int = 10
    PROVISIONING_BASE_BACKOFF_SECONDS: float = 5.0
    PROVISIONING_MAX_BACKOFF_SECONDS: float = 300.0


    @property
    def federation_signing_key_path(self) -> Path:
        """Return the directory path for federation signing keys as a `Path`."""
        return Path(self.FEDERATION_SIGNING_KEY_DIR)

    @property
    def is_production(self) -> bool:
        """Return True when running in the production environment."""
        return self.ENVIRONMENT == EnvironmentEnum.PRODUCTION

    def validate_production_secrets(self) -> None:
        """
        Refuse to boot in production with placeholder secrets or wildcard CORS.

        Called explicitly from the application lifespan (not from
        `__init__`) so that unit tests / local tooling importing
        `Settings` never trip this check unexpectedly -- mirrors
        Yinglima_ERP's identical `validate_production_secrets` pattern.
        """
        if self.is_production and "CHANGE-ME" in self.PLATFORM_JWT_SECRET_KEY:
            raise RuntimeError(
                "PLATFORM_JWT_SECRET_KEY is still set to its placeholder value in a production "
                "environment. Set a strong, random PLATFORM_JWT_SECRET_KEY via the environment."
            )
        if self.is_production and "CHANGE-ME" in self.SERVICE_CREDENTIAL_PEPPER:
            raise RuntimeError(
                "SERVICE_CREDENTIAL_PEPPER is still set to its placeholder value in a production "
                "environment. Set a strong, random SERVICE_CREDENTIAL_PEPPER via the environment."
            )
        if self.is_production and "CHANGE-ME" in self.GLOBAL_AUTH_JWT_SECRET_KEY:
            raise RuntimeError(
                "GLOBAL_AUTH_JWT_SECRET_KEY is still set to its placeholder value in a production "
                "environment. Set a strong, random GLOBAL_AUTH_JWT_SECRET_KEY via the environment."
            )
        if self.is_production and "CHANGE-ME" in self.FEDERATION_CLIENT_SECRET_PEPPER:
            raise RuntimeError(
                "FEDERATION_CLIENT_SECRET_PEPPER is still set to its placeholder value in a production "
                "environment. Set a strong, random FEDERATION_CLIENT_SECRET_PEPPER via the environment."
            )
        if self.is_production:
            yinglima_cred = self.get_service_credential_for_erp("yinglima")
            if not yinglima_cred:
                raise RuntimeError(
                    "Missing or placeholder service credential for Yinglima ERP in production. "
                    "Set ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL in the environment."
                )
            inhyma_cred = self.get_service_credential_for_erp("inhyma")
            if not inhyma_cred:
                raise RuntimeError(
                    "Missing or placeholder service credential for Inhyma ERP in production. "
                    "Set ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL in the environment."
                )
        _secrets = {
            "PLATFORM_JWT_SECRET_KEY": self.PLATFORM_JWT_SECRET_KEY,
            "SERVICE_CREDENTIAL_PEPPER": self.SERVICE_CREDENTIAL_PEPPER,
            "GLOBAL_AUTH_JWT_SECRET_KEY": self.GLOBAL_AUTH_JWT_SECRET_KEY,
            "FEDERATION_CLIENT_SECRET_PEPPER": self.FEDERATION_CLIENT_SECRET_PEPPER,
        }
        _seen: dict[str, str] = {}
        for name, value in _secrets.items():
            if value in _seen.values():
                raise RuntimeError(
                    f"{name} must not equal another secret in this Settings (found a duplicate value). "
                    "Every signing domain must use its own independent secret."
                )
            _seen[name] = value
        if self.is_production and "*" in self.cors_allowed_origins_list:
            raise RuntimeError(
                "CORS_ALLOWED_ORIGINS must not be '*' in a production environment when "
                "CORS_ALLOW_CREDENTIALS is enabled."
            )
        if self.is_production and self.ALLOW_UNSEEDED_DEV_ADMIN_FALLBACK:
            raise RuntimeError(
                "ALLOW_UNSEEDED_DEV_ADMIN_FALLBACK cannot be enabled in a production environment."
            )
        if self.is_production and self.BOOTSTRAP_ADMIN_PASSWORD.strip() in ("", "ChangeMe!12345"):
            raise RuntimeError(
                "BOOTSTRAP_ADMIN_PASSWORD cannot remain empty or the default 'ChangeMe!12345' in production."
            )
        if self.is_production and "sqlite" in self.DATABASE_URL.lower():
            raise RuntimeError(
                "DATABASE_URL cannot use SQLite in a production environment. Configure Supabase PostgreSQL."
            )


@lru_cache
def get_settings() -> Settings:
    """Return the process-wide cached `Settings` instance."""
    return Settings()


settings = get_settings()
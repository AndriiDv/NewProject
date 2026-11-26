from typing import Annotated

from pydantic import field_validator, model_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict
from sqlalchemy.engine import URL


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    database_url: str = "postgresql+asyncpg://meetings:meetings@localhost:5432/meetings"
    # Lambda serves one request per instance at a time, so it runs with a pool of 1.
    db_pool_size: int = 5
    db_max_overflow: int = 10
    # Cognito user pool and app client whose ID tokens the API accepts (make deploy-auth).
    cognito_user_pool_id: str = ""
    cognito_client_id: str = ""
    # The pool's jwks.json. Set on AWS, where the function has no internet access; locally the
    # keys are downloaded on first use.
    cognito_jwks: str = ""
    cors_origins: Annotated[list[str], NoDecode] = [
        "http://localhost:5173",
        "http://localhost:3000",
    ]

    # Cloud Run: the URL is built from parts, so the password can come from Secret Manager as its
    # own variable (DB_PASSWORD) and the connection goes through the Cloud SQL unix socket
    # (DB_SOCKET_DIR=/cloudsql/<project>:<region>:<instance>). Unset elsewhere.
    db_user: str = ""
    db_password: str = ""
    db_name: str = ""
    db_socket_dir: str = ""

    @model_validator(mode="after")
    def build_database_url(self) -> Settings:
        if self.db_socket_dir and self.db_password:
            self.database_url = URL.create(
                "postgresql+asyncpg",
                username=self.db_user,
                password=self.db_password,
                database=self.db_name,
                query={"host": self.db_socket_dir},
            ).render_as_string(hide_password=False)
        return self

    @field_validator("cors_origins", mode="before")
    @classmethod
    def split_origins(cls, value: object) -> object:
        if isinstance(value, str):
            return [origin.strip() for origin in value.split(",") if origin.strip()]
        return value


settings = Settings()

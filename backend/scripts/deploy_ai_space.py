"""Create or update the FurniSmart AI helper on Hugging Face Spaces (free CPU) from ../ai_space.

Needs a one-time `hf auth login` with a Write token (the token stays on this computer).

    cd backend
    .venv\\Scripts\\python scripts/deploy_ai_space.py            # deploy / update the code
    .venv\\Scripts\\python scripts/deploy_ai_space.py --new-key  # also make a new shared key

With --new-key (and on the first deploy) a random key is stored as the Space secret FURNISMART_KEY
and printed once: put the same value in Render's environment as STAGING_AI_KEY, and the printed
URL as STAGING_AI_URL.
"""

import secrets
import sys
from pathlib import Path

from huggingface_hub import HfApi

NAME = "furnismart-ai"
SOURCE = Path(__file__).resolve().parents[2] / "ai_space"


def main() -> None:
    api = HfApi()
    user = api.whoami()["name"]
    repo = f"{user}/{NAME}"
    existed = api.repo_exists(repo, repo_type="space")
    api.create_repo(repo, repo_type="space", space_sdk="docker", exist_ok=True)
    if not existed or "--new-key" in sys.argv:
        key = secrets.token_urlsafe(32)
        api.add_space_secret(repo, "FURNISMART_KEY", key)
        print(f"STAGING_AI_KEY={key}")
    api.upload_folder(folder_path=str(SOURCE), repo_id=repo, repo_type="space",
                      commit_message="Deploy FurniSmart AI helper")
    host = f"{user}-{NAME}".lower().replace("_", "-")
    print(f"STAGING_AI_URL=https://{host}.hf.space")
    print(f"Space page: https://huggingface.co/spaces/{repo}")


if __name__ == "__main__":
    main()

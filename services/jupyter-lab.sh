#!/bin/bash
#
# neue Jupyter Umgebung, lokal auf VM

echo "🚀 [INFO] Starte JupyterLab Installation..."

sudo apt-get install -y --no-install-recommends python3-venv uuid python3-pip libarchive-tools python3-dev

# Installiert und aktiviert Juypter Lab

python3 -m venv ~/.jupyter
source ~/.jupyter/bin/activate
pip install --upgrade pip
pip install jupyterlab dotenv
pip install openai

# Jupyter Libraries fuer AI

if [ "$SKIP_LIBRARIES" = "true" ]
then
    echo "- [INFO] Installation Libraries überspringen"
else
    # OpenAI API als separater Kernel (Chat)
    python3 -m venv ~/.ai
    source ~/.ai/bin/activate
    pip install ipykernel mcp requests dotenv
    pip install openai openai-agents pydantic
    pip install nbconvert
    pip install -U ipywidgets datasets pyarrow huggingface_hub fsspec transformers accelerate sentence-transformers sentencepiece peft pypdf requests tqdm numpy einops pyyaml
    python3 -m ipykernel install --user --name=ai --display-name "python3 (ai)"
fi

# Public IP anhand Cloud Provider setzen, WireGuard ueberschreibt alle
curl -fsSL https://raw.githubusercontent.com/mc-b/lerncloud/main/scripts/get-server-ip.sh | bash | tee ~/data/server-ip

# llmeng-Kernel nur installieren, wenn die LLM-URL angegeben ist.
if [ -n "${LLM_URL:-}" ]; then
    echo "- [INFO] Installiere llmeng-Kernel..."

    (
        set -e

        sudo apt-get install -y --no-install-recommends git git-lfs curl rsync tesseract-ocr tesseract-ocr-deu tesseract-ocr-eng poppler-utils libgl1 libglib2.0-0

        cd "$HOME"
        if [ ! -d llmeng.gb10 ]; then
            git clone https://github.com/mc-b/llmeng.gb10 --branch v3
        fi
        cd llmeng.gb10

        # Konfiguration unabhängig vom optionalen ai-Kernel auslesen.
        source "$HOME/.jupyter/bin/activate"
        python3 -m pip install pyyaml

        # Service-URLs für die lokale JupyterLab-Installation setzen.
        python3 - "$LLM_URL" <<'PY'
import sys
from pathlib import Path
import yaml

path = Path("config/config.yaml")
config = yaml.safe_load(path.read_text())
config["global"]["llm"]["url"] = sys.argv[1]
config["global"]["qdrant"]["url"] = "http://localhost:30033"
config["global"]["openWebUIUrl"] = "http://localhost:30080"
path.write_text(yaml.safe_dump(config, sort_keys=False, allow_unicode=True))
PY

        NS="${NS:-llmeng}"
        DATA_ROOT="$(python3 config/instance.py "$NS" data-root)"
        PROJECT_ROOT="$(python3 config/instance.py "$NS" project-root)"
        VLLM_ROOT=$(python3 config/instance.py vllm data-root)

        # HostPath-Verzeichnisse gemäss llmeng README vorbereiten.
        sudo install -d -o 1000 -g 1000 "$VLLM_ROOT/runtime"        
        sudo install -d -o 1000 -g 1000 \
            "${PROJECT_ROOT:?PROJECT_ROOT is missing}/" "${DATA_ROOT:?DATA_ROOT is missing}" \
            "$DATA_ROOT"/{kb,kb-output,jupyterlab,runtime,open-webui} \
            "$DATA_ROOT"/kb-output/{qdrant,qdrant/storage,lora,images} \
            "$DATA_ROOT"/open-webui/{open-webui,open-webui/data,open-webui/cache} \
            "$DATA_ROOT"/open-terminal/workspace

        sudo rsync -a --checksum --chown=1000:1000 \
            --exclude='__pycache__/' \
            --exclude='.ipynb_checkpoints/' \
            notebooks lib config prompts \
            "${PROJECT_ROOT}/"

        if [ -d data ]; then
            sudo rsync -a --checksum --chown=1000:1000 data "${PROJECT_ROOT}/"
        fi

        sudo rsync -aR --checksum --chown=1000:1000 \
            helm/llm/models \
            "${PROJECT_ROOT}/"

        # Vorhandene Verknüpfungen beibehalten.
        [ -e "$HOME/project" ] || [ -L "$HOME/project" ] || \
            ln -s "$PROJECT_ROOT" "$HOME/project"

        # Auch das native JupyterLab erreicht den gemeinsamen Workspace.
        [ -e "$HOME/open-terminal" ] || [ -L "$HOME/open-terminal" ] || \
            ln -s "$DATA_ROOT/open-terminal/workspace" "$HOME/open-terminal"

        bash "$PWD/helm/jupyterlab/files/install-kernel.sh" "$PWD/helm/jupyterlab/files/requirements.txt"
        
        # Kubernetes-Konfiguration im Home-Verzeichnis von Open Terminal bereitstellen.
        TERMINAL_KUBE_DIR="$DATA_ROOT/open-terminal/workspace/.kube"
        if [ -f "$HOME/.kube/config" ]; then
            sudo install -d -m 700 -o 1000 -g 1000 "$TERMINAL_KUBE_DIR"
            sudo install -m 600 -o 1000 -g 1000 "$HOME/.kube/config" "$TERMINAL_KUBE_DIR/config"
        elif sudo test -f /etc/rancher/k3s/k3s.yaml; then
            SERVER_IP="$(tr -d '\r\n' < "$HOME/data/server-ip")"
            if [ -z "$SERVER_IP" ]; then
                echo "[FEHLER] $HOME/data/server-ip ist leer; k3s-Konfiguration kann nicht angepasst werden." >&2
                exit 1
            fi
            sudo install -d -m 700 -o 1000 -g 1000 "$TERMINAL_KUBE_DIR"
            (
                umask 077
                kube_tmp="$(mktemp)"
                trap 'rm -f "$kube_tmp"' EXIT
                sudo cat /etc/rancher/k3s/k3s.yaml > "$kube_tmp"
                python3 - "$kube_tmp" "$SERVER_IP" <<'PYKUBE'
import sys
from pathlib import Path

path = Path(sys.argv[1])
path.write_text(path.read_text().replace("127.0.0.1", sys.argv[2]))
PYKUBE
                sudo install -m 600 -o 1000 -g 1000 "$kube_tmp" "$TERMINAL_KUBE_DIR/config"
            )
        else
            echo "[WARN] Keine Kubernetes-Konfiguration für Open Terminal gefunden." >&2
        fi

        # Qdrant, Open Terminal und Open WebUI (Secret vor WebUI bereitstellen).
        helm upgrade --install qdrant ./helm/qdrant -n "$NS" -f config/config.yaml --create-namespace  --set service.type=NodePort --wait
        helm upgrade --install open-terminal ./helm/open-terminal -n "$NS" -f config/config.yaml -f config/sources.yaml --wait --timeout 30m
        helm upgrade --install open-webui ./helm/open-webui -n "$NS" -f config/config.yaml -f config/sources.yaml --set service.type=NodePort --wait --timeout 45m

        # Qdrant-Archiv über den lokalen NodePort importieren.
        if [ -f "$PROJECT_ROOT/data/qdrant-kb.tgz" ]; then
            echo "- [INFO] Importiere Qdrant-Archiv..."
            (
                cd "$PROJECT_ROOT"
                "${LLMENG_KERNEL_DIR:-$HOME/.venvs/llmeng}/bin/python3" -m lib.qdrant_archive import data/qdrant-kb.tgz
            )
        else
            echo "- [INFO] Kein Qdrant-Archiv vorhanden: $PROJECT_ROOT/data/qdrant-kb.tgz"
        fi
        
    )
    if [ "$?" -ne 0 ]; then
        echo "[WARN] llmeng-Installation fehlgeschlagen."
    fi    
fi

# Jupyter Lab as Service
cat <<%EOF% | sudo tee /etc/systemd/system/jupyterlab.service
[Unit]
Description=Jupyter Lab

[Service]
Type=simple
EnvironmentFile=-/etc/environment
PIDFile=/run/jupyter.pid
ExecStart=/home/ubuntu/.jupyter/bin/jupyter lab --ip=0.0.0.0 --port=18888 --no-browser --ServerApp.default_url=/lab --ServerApp.token=''
User=ubuntu
Group=ubuntu
WorkingDirectory=/home/ubuntu
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
%EOF%

# Titel setzen

get_appname() {
    local cloud_provider app_name

    cloud_provider="$(cloud-init query v1.cloud_name 2>/dev/null || true)"

    case "$cloud_provider" in
        "aws" | "azure" | "gcloud")
            app_name="${APPNAME:-Lab}-$(sudo cloud-init query ds.meta_data.public_hostname)"
            ;;
        "maas")
            app_name="${APPNAME:-Lab}-$(hostname).maas"
            ;;
        "multipass")
            app_name="${APPNAME:-Lab}.mshome.net"
            ;;
        *)
            app_name="$(hostname 2>/dev/null)"
            ;;
    esac

    printf '%s\n' "$app_name"
}

APPNAME="$(get_appname)"

mkdir -p "$HOME/.jupyter/labconfig"

cat <<EOF | sudo -u ubuntu tee /home/ubuntu/.jupyter/labconfig/page_config.json
{
  "appName": "${APPNAME}"
}
EOF

# lernkube Public Key
curl https://raw.githubusercontent.com/mc-b/lerncloud/main/ssh/lerncloud >~/.ssh/id_rsa
chmod 600 ~/.ssh/id_rsa

# SSH keine Verwendung von .ssh/known_hosts
cat <<EOF >~/.ssh/config
StrictHostKeyChecking no
UserKnownHostsFile /dev/null
LogLevel error
EOF

# Eindeutige UUID pro Installation fuer IoT
echo "UUID=\"$(uuid)\"" >~/data/uuid.py

# Umgebungsvariablen fuer K8s AI Server, OpenAI und Hugging Face 
cat <<'EOF' > ~/data/env.py
OPENAI_API_KEY="${OPENAI_API_KEY}"
OPENAI_PROJECT_ID="${OPENAI_PROJECT_ID}"
HF_TOKEN="${HF_TOKEN}"
AI_MODEL="gpt-5.4"
AI_BASE_URL="https://api.openai.com/v1"
AI_KUBECONFIG="${AI_KUBECONFIG}"
AI_NAME="${AI_NAME}"
AI_IP="${AI_IP}"
EOF

# %%ai und weitere %% Unterstuetzung Magics
mkdir -p ~/.ipython/profile_default/startup && \
curl -fsSL https://github.com/mc-b/lerncloud/archive/refs/heads/main.zip | \
bsdtar -xvf- \
  --strip-components=3 \
  -C ~/.ipython/profile_default/startup \
  lerncloud-main/jupyterlab/startup >/dev/null

# Start JuypterLab Services
sudo systemctl daemon-reload
sudo systemctl enable jupyterlab.service
sudo systemctl restart jupyterlab.service

echo "✅ [INFO] JupyterLab wurde erfolgreich installiert!"

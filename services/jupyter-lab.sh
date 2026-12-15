#!/bin/bash
#
# neue Jupyter Umgebung, lokal auf VM

echo "🚀 [INFO] Starte JupyterLab Installation..."

sudo apt-get install -y --no-install-recommends python3-venv uuid python3-pip libarchive-tools python3-dev

# Installiert und aktiviert Juypter Lab

python3 -m venv ~/.jupyter
source .jupyter/bin/activate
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
    python3 -m ipykernel install --user --name=ai --display-name "Python (ai)"

    # Dokumenten- und Bildaufbereitung (Extract)
    python3 -m venv ~/.extract
    source ~/.extract/bin/activate
    pip install ipykernel ipywidgets requests dotenv tqdm
    pip install numpy pandas pyarrow matplotlib nbformat pyyaml
    pip install docling pypdf pymupdf pillow opencv-python-headless pytesseract
    pip install openai torch transformers accelerate
    python3 -m ipykernel install --user --name=extract --display-name "Python (extract)"

    # Embeddings und Vektordatenbank (RAG)
    python3 -m venv ~/.rag
    source ~/.rag/bin/activate
    pip install ipykernel ipywidgets requests dotenv tqdm
    pip install numpy pandas pyarrow nbformat pyyaml
    pip install openai qdrant-client sentence-transformers fastembed
    python3 -m ipykernel install --user --name=rag --display-name "Python (rag)"

    # Trainingsdaten, Fine-Tuning und Evaluation (LoRA)
    python3 -m venv ~/.lora
    source ~/.lora/bin/activate
    pip install ipykernel ipywidgets requests dotenv tqdm
    pip install numpy pandas pyarrow nbformat pyyaml psutil
    pip install openai qdrant-client sentence-transformers fastembed
    pip install torch transformers accelerate peft datasets huggingface_hub safetensors sentencepiece
    python3 -m ipykernel install --user --name=lora --display-name "Python (lora)"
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

mkdir -p .jupyter/labconfig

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

# Public IP anhand Cloud Provider setzen, WireGuard ueberschreibt alle
curl -fsSL https://raw.githubusercontent.com/mc-b/lerncloud/main/scripts/get-server-ip.sh | bash | tee ~/data/server-ip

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
export PATH="$PATH:$HOME/yandex-cloud/bin"
YC_TOKEN=$(yc iam create-token) || return 1
YC_CLOUD_ID=$(yc config get cloud-id) || return 1
YC_FOLDER_ID=$(yc config get folder-id) || return 1
export YC_TOKEN YC_CLOUD_ID YC_FOLDER_ID
if [[ -z ${TF_VAR_admin_cidr:-} ]]; then
    admin_ip=$(curl -4fsS --max-time 10 https://api.ipify.org) || return 1
    export TF_VAR_admin_cidr="$admin_ip/32"
fi

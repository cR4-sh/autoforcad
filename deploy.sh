#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
if [[ ${1:-} == image ]]; then shift; exec ./image/build.sh "$@"; fi
export ANSIBLE_CONFIG="$PWD/ansible/ansible.cfg"
if [[ ${1:-} == start ]]; then exec ansible-playbook ansible/start.yml; fi
source terraform/creds.sh

if [[ ${1:-} == testbox || ${1:-} == testbox-destroy ]]; then
    vars=()
    if [[ -f terraform/golden.auto.tfvars ]]; then
        vars+=(-var-file=../terraform/golden.auto.tfvars)
    fi
    tofu -chdir=testbox init -input=false
    if [[ $1 == testbox-destroy ]]; then
        tofu -chdir=testbox destroy "${vars[@]}"
        exit
    fi
    tofu -chdir=testbox apply -auto-approve "${vars[@]}"
    ip=$(tofu -chdir=testbox output -raw ip)
    ansible-playbook -i testbox, -e "ansible_host=$ip" ansible/testbox.yml
    echo "ssh ubuntu@$ip"
    exit
fi

tofu -chdir=terraform init -input=false
case "${1:-apply}" in
    plan) exec tofu -chdir=terraform plan ;;
    destroy)
        tofu -chdir=terraform destroy -parallelism=20
        rm -f ansible/known_hosts ansible/known_hosts.old
        exit ;;
    apply) ;;
    *) echo "Usage: $0 [image [vulnbox]|plan|apply|start|destroy|testbox|testbox-destroy]" >&2; exit 2 ;;
esac
command -v wg >/dev/null || { echo "Install wireguard-tools" >&2; exit 1; }
if [[ ! -s terraform/vulnbox.auto.tfvars && -z ${TF_VAR_vulnbox_image_id:-} ]] &&
   ! tar -tf ansible/services.tar 2>/dev/null | grep -Ex '(\./)?services/start_all.sh' >/dev/null; then
    echo "Expected services/start_all.sh in ansible/services.tar" >&2
    exit 1
fi
ansible-playbook -i localhost, --syntax-check ansible/playbook.yml
tofu -chdir=terraform apply -auto-approve -parallelism=20
ansible-playbook ansible/playbook.yml

#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source terraform/creds.sh
export ANSIBLE_CONFIG="$PWD/ansible/ansible.cfg"

case "${1:-docker}" in
    docker)   kind=docker;   target=terraform/golden.auto.tfvars ;;
    vulnbox)  kind=vulnbox;  target=terraform/vulnbox.auto.tfvars ;;
    *) echo "Usage: ./deploy.sh image [vulnbox]" >&2; exit 2 ;;
esac

exec 9<image
flock -n 9 || { echo "Image build already running" >&2; exit 1; }
tofu -chdir=image init -input=false
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
tf_args=()
extra=()
if [[ $kind == vulnbox ]]; then
    export TF_VAR_vulnbox=true
    if [[ -f terraform/golden.auto.tfvars ]]; then
        tf_args+=(-var-file=../terraform/golden.auto.tfvars)
    fi
    git clone --quiet --sparse --filter=blob:none --depth=1 \
        https://github.com/cR4-sh/winter-ad-training26.git "$tmp/release"
    git -C "$tmp/release" sparse-checkout set services checkers
    revision=$(git -C "$tmp/release" rev-parse HEAD)
    git -C "$tmp/release" archive --format=tar.gz HEAD services > "$tmp/services.tar.gz"
    git -C "$tmp/release" archive --format=tar.gz HEAD checkers > "$tmp/checkers.tar.gz"
    extra=(-e "services_archive=$tmp/services.tar.gz services_revision=$revision")
    echo "Building services from winter-ad-training26 $revision"
fi

# Prefer the test VPC, then the game VPC. The builder always gets its own subnet.
if [[ -z ${TF_VAR_builder_network_id:-} ]]; then
    network=$(yc vpc network list --format json --jq \
        '[.[] | select(.name=="autoforcad-testbox" or .name=="autoforcad")] | sort_by(.name) | last | .id // empty')
    if [[ -n $network ]]; then export TF_VAR_builder_network_id="$network"; fi
fi

run_stage() {
    local stage=$1
    shift
    ssh-keygen -q -t ed25519 -N '' -C "autoforcad-$stage" -f "$tmp/$stage"
    TF_VAR_builder_key=$(cat "$tmp/$stage.pub")
    export TF_VAR_builder_key
    tofu -chdir=image apply -auto-approve -input=false "$@"
    local ip
    ip=$(tofu -chdir=image output -raw builder_ip)
    printf '[image_builder]\n%s\n' "$ip" > "$tmp/hosts"
    ansible-playbook -i "$tmp/hosts" "image/$stage.yml" -u ubuntu --private-key "$tmp/$stage" \
        --ssh-common-args="-F /dev/null -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$tmp/$stage.known_hosts" \
        "${extra[@]}"
}

cleanup() {
    rm -r "$tmp"
    tofu -chdir=image destroy -auto-approve -input=false
}
trap cleanup EXIT
run_stage prepare "${tf_args[@]}"

vm=$(tofu -chdir=image output -raw builder_id)
disk=$(tofu -chdir=image output -raw disk_id)
yc compute instance stop --id "$vm"
family=autoforcad-$kind
name="$family-$(date -u +%Y%m%d-%H%M%S)"
id=$(yc compute image create "$name" --family "$family" --source-disk-id "$disk" \
    --os-type linux --format json --jq 'select(.status == "READY") | .id')
[[ $id =~ ^[a-z0-9]+$ ]]
echo "Created $name ($id)"
if [[ $kind == vulnbox ]]; then
    run_stage verify -replace=yandex_compute_instance.builder \
        -var="docker_image_id=$id" -var=verify_offline=true
    install -m 0644 "$tmp/checkers.tar.gz" ansible/roles/forcad-setup/files/checkers-26.tar.gz
fi
printf '%s_image_id = "%s"\n' "$kind" "$id" > "$target.tmp"
mv "$target.tmp" "$target"
echo "Golden image ready: $name ($id)"

all:
  vars:
    ansible_user: ubuntu
    ansible_ssh_common_args: '-F "{{ inventory_dir }}/ssh_config"'
    ansible_python_interpreter: /usr/bin/python3
  hosts:
    jury:
      ansible_host: ${public}
      private_ip: ${ips.jury}
    forcad:
      ansible_host: ${ips.forcad}
    monitoring:
      ansible_host: ${ips.monitoring}
  children:
    vulnboxes:
      hosts:
%{ for id in ids ~}
        vlnbx_${id}:
          ansible_host: ${ips["vlnbx_${id}"]}
          team_id: ${id}
%{ endfor ~}

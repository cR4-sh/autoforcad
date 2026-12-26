Host jury ${public}
    HostName ${public}

Host jury
    ControlMaster auto
    ControlPath ~/.ssh/autoforcad-%C
    ControlPersist 60

%{ for name, ip in ips ~}
%{ if name != "jury" ~}
Host ${name} ${ip}
    HostName ${ip}
    ProxyJump jury

%{ endif ~}
%{ endfor ~}
Host *
    User ubuntu
    IdentityFile "${key}"
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
    UserKnownHostsFile "${dir}/known_hosts"

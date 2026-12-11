# Checklist de Validação Pós-Instalação (Frontend-Only — Executar somente após autorização)

- [ ] `/usr/local/libexec/territorios` pertence a `root:root` com modo `0755`.
- [ ] `/usr/local/libexec/territorios/remote-deploy.sh` pertence a `root:root` com modo `0755` e SHA-256 idêntico ao `COMPONENT_HASHES.sha256`.
- [ ] `/etc/sudoers.d/territorios-deploy` pertence a `root:root` com modo `0440` e aprovado em `visudo -c`.
- [ ] `/etc/territorios/lab.conf` **não existe** na VPS de produção.
- [ ] `/opt/territorios` pertence a `root:root` (não symlink) e `.deploy-history` pertence a `root:root` (`0700`).
- [ ] `secti-gustavo` **não** pertence ao grupo `docker` nem possui `NOPASSWD: ALL`.
- [ ] `sudo -l -U secti-gustavo` exibe exclusivamente `^rollback$` e `^deploy --target web --stream-tar --sha256 [0-9a-f]{64} --size [1-9][0-9]{0,9}$`.
- [ ] `%USERPROFILE%\.ssh\known_hosts` na estação Windows contém a host key oficial verificada de `72.61.132.112`.
- [ ] Invocação `sudo -n /usr/local/libexec/territorios/remote-deploy.sh deploy --target export ...` ou `--target both ...` é negada pelo `sudo`.
- [ ] Container `territorios-export` e variável `EXPORT_TAG` permanecem com o mesmo ID/tag antes e depois de deploy/rollback `web`.

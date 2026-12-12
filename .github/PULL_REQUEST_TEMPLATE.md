> This template is just a guide! Feel free to delete or modify sections if they don't apply to your specific changes.

## Description
<!-- Please include a summary of the changes. If this resolves an open issue, link it here. -->

## Type of change
- [ ] Bug fix
- [ ] New role / feature
- [ ] Refactor / Code improvement
- [ ] Documentation update

## Ansible Homelab Checklist
<!-- Please review and check the following before submitting your PR. -->
- [ ] **Security:** No unencrypted passwords, API tokens, SSH keys, or actual vault files are included in this PR.
- [ ] **Vault:** If new secure variables were added, I have added dummy data for them in the `.example` vault file.
- [ ] **Checks:** `make lint check` passes (from `ansible/`); CI also runs shellcheck and the backup end-to-end test.
- [ ] **Testing:** I have tested these changes on my own setup (or explained below why I couldn't).

## Testing Instructions / Notes (Optional)
<!-- How can I verify your changes? Mention any specific playbooks, roles, or OS versions this applies to. -->

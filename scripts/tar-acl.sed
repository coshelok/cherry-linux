# Tar 1.35 uses private helpers with names introduced by libacl 2.4.
s/\b(acl_(get_file|set_file|delete_def_file)_at)\b/cherry_\1/g

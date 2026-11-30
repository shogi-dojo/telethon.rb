# Runs every test file in one CRuby program (`rake test`). `spin test` compiles and runs each test/*.rb
# on its own and diffs it against CRuby; that is the gate. Files are listed, not globbed: see meta_test.
require_relative "../test/cli_test"
require_relative "../test/client_test"
require_relative "../test/crypto_test"
require_relative "../test/meta_test"
require_relative "../test/network_test"
require_relative "../test/objects_parity_test"
require_relative "../test/session_test"
require_relative "../test/telethon_parity_test"
require_relative "../test/tl_test"
require_relative "../test/updates_parity_test"
require_relative "../test/updates_test"

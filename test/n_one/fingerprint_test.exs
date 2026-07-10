defmodule NOne.FingerprintTest do
  use ExUnit.Case, async: true

  alias NOne.Fingerprint

  test "query/1 normalizes literals, placeholders, and whitespace" do
    assert Fingerprint.query(" SELECT  *  FROM users WHERE id = $12 AND name = 'Ada' AND score = 4.5 ") ==
             "SELECT * FROM users WHERE id = ? AND name = ? AND score = ?"

    assert Fingerprint.query(:not_sql) == ":not_sql"
  end

  test "command/1 extracts a normalized command" do
    assert Fingerprint.command("  select * from users") == "SELECT"
    assert Fingerprint.command("") == nil
    assert Fingerprint.command(nil) == nil
  end

  test "params_hash/1 is deterministic and treats nil as an empty parameter list" do
    assert Fingerprint.params_hash([1, 2]) == Fingerprint.params_hash([1, 2])
    assert Fingerprint.params_hash(nil) == Fingerprint.params_hash([])
  end
end

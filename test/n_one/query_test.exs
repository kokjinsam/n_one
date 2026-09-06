defmodule NOne.QueryTest do
  use ExUnit.Case, async: true

  alias NOne.Query

  test "query/1 normalizes literals, placeholders, and whitespace" do
    assert Query.normalize(" SELECT  *  FROM users WHERE id = $12 AND name = 'Ada' AND score = 4.5 ") ==
             {:normalized, "SELECT * FROM users WHERE id = ? AND name = ? AND score = ?"}

    assert Query.normalize(:not_sql) == {:original, ":not_sql"}
  end

  test "normalization preserves quoted identifiers and their whitespace" do
    assert Query.normalize(~s|SELECT  "item  12" , `part  3`, [slot  4] FROM "table9"|) ==
             {:normalized, ~s|SELECT "item  12" , `part  3`, [slot  4] FROM "table9"|}

    assert Query.normalize(~s|SELECT "a""12", 'it''s  4', col7 FROM t9 WHERE id = 42|) ==
             {:normalized, ~s|SELECT "a""12", ?, col7 FROM t9 WHERE id = ?|}

    assert Query.normalize("SELECT account$1, row12 FROM table34") ==
             {:normalized, "SELECT account$1, row12 FROM table34"}
  end

  test "normalization recognizes comments without changing their contents" do
    assert Query.normalize("SELECT 1 /* keep  22 and 'x' */ -- keep  33\n FROM t") ==
             {:normalized, "SELECT ? /* keep  22 and 'x' */ -- keep  33\nFROM t"}

    assert Query.normalize("SELECT 1 -- note\r\n + 2") ==
             {:normalized, "SELECT ? -- note\n+ ?"}

    assert Query.normalize("SELECT 1 -- note") == {:normalized, "SELECT ? -- note"}

    nested = "SELECT 1 /* outer /* inner */ 22 */"
    assert Query.normalize(nested) == {:original, nested}
  end

  test "normalization supports PostgreSQL dollar-quoted literals" do
    assert Query.normalize("SELECT $$hello  12$$, $body$hello 'x' 13$body$, $2") ==
             {:normalized, "SELECT ?, ?, ?"}

    unsupported = "SELECT $café$hello$café$"
    assert Query.normalize(unsupported) == {:original, unsupported}
  end

  test "normalization preserves Unicode and dollar-sign identifiers" do
    assert Query.normalize("SELECT café1 FROM t") == {:normalized, "SELECT café1 FROM t"}
    assert Query.normalize("SELECT café2 FROM t") == {:normalized, "SELECT café2 FROM t"}

    assert Query.normalize("SELECT account$tag$one$tag$ FROM t") ==
             {:normalized, "SELECT account$tag$one$tag$ FROM t"}

    assert Query.normalize("SELECT account$tag$two$tag$ FROM t") ==
             {:normalized, "SELECT account$tag$two$tag$ FROM t"}
  end

  test "unsupported Unicode in unquoted tokens keeps the complete original identity" do
    first = ~s|SELECT ☃1 FROM (VALUES (11,22)) AS t("☃1", "☃2")|
    second = ~s|SELECT ☃2 FROM (VALUES (11,22)) AS t("☃1", "☃2")|
    partially_normalizable = "SELECT 42, ☃1 FROM t"

    assert Query.normalize(first) == {:original, first}
    assert Query.normalize(second) == {:original, second}
    assert Query.normalize(first) != Query.normalize(second)
    assert Query.normalize(partially_normalizable) == {:original, partially_normalizable}
  end

  test "PostgreSQL escape strings keep their complete original identity" do
    for query <- [
          "SELECT E'\\' || 1 -- ' AS x",
          "SELECT e'x' || 1 -- ' AS x",
          "SELECT 1, E'escaped'"
        ] do
      assert Query.normalize(query) == {:original, query}
    end

    assert Query.normalize("SELECT 'ordinary', 1") == {:normalized, "SELECT ?, ?"}
  end

  test "malformed constructs keep their complete original identity" do
    assert Query.normalize(" SELECT 1 AND name = 'unfinished") ==
             {:original, " SELECT 1 AND name = 'unfinished"}

    assert Query.normalize("SELECT 1 /* unfinished") == {:original, "SELECT 1 /* unfinished"}
    assert Query.normalize("SELECT $tag$unfinished") == {:original, "SELECT $tag$unfinished"}
  end
end

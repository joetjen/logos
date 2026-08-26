defmodule Logos.FormatTest do
  use ExUnit.Case, async: true

  alias Logos.Format

  describe "basic reindentation / spacing" do
    test "collapses extra whitespace between siblings to one space" do
      assert Format.format("(  +   1    2  )") == {:ok, "(+ 1 2)\n"}
    end

    test "no space before a closing paren" do
      assert Format.format("(+ 1 2 )") == {:ok, "(+ 1 2)\n"}
    end

    test "already-formatted single-line input is unchanged (module-content-wise)" do
      assert Format.format("(+ 1 2)") == {:ok, "(+ 1 2)\n"}
    end
  end

  describe "2-space indent, not aligned to first argument" do
    test "a defn body indents 2 spaces from the opening form" do
      src = "(defn foo [a b]\n(+ a b))"
      assert {:ok, out} = Format.format(src)
      assert out == "(defn foo [a b]\n  (+ a b))\n"
    end

    test "nested forms indent 2 spaces per level" do
      src = "(let [a 1]\n(let [b 2]\n(+ a b)))"
      assert {:ok, out} = Format.format(src)
      assert out == "(let [a 1]\n  (let [b 2]\n    (+ a b)))\n"
    end
  end

  describe "comments survive verbatim" do
    test "a trailing comment stays attached to the same line" do
      src = "(+ 1 2) ; sum\n(+ 3 4)"
      assert {:ok, out} = Format.format(src)
      assert out == "(+ 1 2) ; sum\n(+ 3 4)\n"
    end

    test "a leading comment before the first form survives" do
      src = "; header comment\n(foo)"
      assert {:ok, out} = Format.format(src)
      assert out == "; header comment\n(foo)\n"
    end

    test "a standalone comment inside a form, before the closing paren, survives and forces the paren onto its own dedented line" do
      src = "(foo\na\n; a comment\n)"
      assert {:ok, out} = Format.format(src)
      assert out == "(foo\n  a\n  ; a comment\n)\n"
    end

    test "a comment between two top-level forms survives" do
      src = "(a)\n; between\n(b)"
      assert {:ok, out} = Format.format(src)
      assert out == "(a)\n; between\n(b)\n"
    end

    test "comment text itself is preserved verbatim, including internal punctuation" do
      src = "(a) ; TODO: fix this -- see issue #42\n(b)"
      assert {:ok, out} = Format.format(src)
      assert out =~ "; TODO: fix this -- see issue #42"
    end
  end

  # **Where a blank line was, not merely that there was one.** A
  # standalone comment nearly always documents the form *below* it,
  # and the blank line above it is what separates it from the form
  # above.
  describe "blank lines keep their place" do
    test "a blank line between two forms survives" do
      assert {:ok, "(a)\n\n(b)\n"} = Format.format("(a)\n\n(b)\n")
    end

    test "and a run of them collapses to one" do
      assert {:ok, "(a)\n\n(b)\n"} = Format.format("(a)\n\n\n\n(b)\n")
    end

    test "no blank line stays no blank line" do
      assert {:ok, "(a)\n(b)\n"} = Format.format("(a)\n(b)\n")
    end

    # The one that made every documenting comment describe the wrong
    # form: the blank was emitted after the comments whatever the
    # source said, so the comment moved up against the form above and
    # a gap opened before the thing it describes.
    test "a blank above a comment stays above it" do
      assert {:ok, "(a)\n\n; about b\n(b)\n"} = Format.format("(a)\n\n; about b\n(b)\n")
    end

    test "and a blank below one stays below it" do
      assert {:ok, "(a)\n; heading\n\n(b)\n"} = Format.format("(a)\n; heading\n\n(b)\n")
    end

    test "a comment with no blank around it gains none" do
      assert {:ok, "(a)\n; tight\n(b)\n"} = Format.format("(a)\n; tight\n(b)\n")
    end

    test "and a trailing comment does not confuse either" do
      src = "(a) ; trailing\n\n; about b\n(b)\n"

      assert {:ok, ^src} = Format.format(src)
    end

    test "inside a form as well as between them" do
      assert {:ok, "(f 1\n\n  2)\n"} = Format.format("(f 1\n\n2)\n")
    end
  end

  describe "reader-macro prefixes attach with no space" do
    test "quote" do
      assert Format.format("' foo") == {:ok, "'foo\n"}
    end

    test "syntax-quote / unquote / unquote-splice" do
      assert Format.format("` (a ~ b ~@ c)") == {:ok, "`(a ~b ~@c)\n"}
    end

    test "meta" do
      assert Format.format("^ :private x") == {:ok, "^:private x\n"}
    end

    test "a bare tagged-literal # attaches to its tag" do
      assert Format.format(~S[# inst "2020-01-01"]) == {:ok, ~S[#inst "2020-01-01"] <> "\n"}
    end
  end

  # Regression: a first draft made `#`-attaching a blind text-suffix
  # check ("does the accumulated line so far end in `#`?"), which also
  # wrongly matched an ordinary symbol whose own text just happens to end
  # in `#` (auto-gensym syntax, `g#`/`x#`) -- gluing it to whatever
  # token followed with no space, corrupting real stdlib source
  # (`priv/stdlib/core.logos`'s `or` macro) into an unparseable single
  # token the first time this ran for real. Caught by re-running the
  # formatter and diffing actual stdlib files before trusting the fix,
  # not just this synthetic test alone -- kept here as the permanent
  # regression coverage.
  describe "auto-gensym symbols (g#/x#) are not mistaken for the # prefix" do
    test "a gensym symbol keeps its trailing space before the next token" do
      assert Format.format("(let [g# 1] (cond g# g# true 2))") ==
               {:ok, "(let [g# 1] (cond g# g# true 2))\n"}
    end

    test "a gensym symbol immediately before an unquote keeps its space" do
      assert Format.format("`(let [g# ~x] g#)") == {:ok, "`(let [g# ~x] g#)\n"}
    end
  end

  describe "formatted?/1" do
    test "true for output already produced by format/1" do
      {:ok, out} = Format.format("(defn foo [a b]\n(+ a b))")
      assert Format.formatted?(out)
    end

    test "false for unformatted source" do
      refute Format.formatted?("(  +   1 2)")
    end

    test "false for malformed source (tokenizer error)" do
      refute Format.formatted?("(+ 1 2")
    end
  end

  describe "idempotency: formatting already-formatted output is a no-op" do
    for src <- [
          "(+ 1 2)",
          "(defn foo [a b]\n  (+ a b))",
          "(+ 1 2) ; sum\n(+ 3 4)",
          "(foo\n  a\n  ; a comment\n)",
          "\#{1 2 3}",
          "'(a b c)"
        ] do
      test "idempotent for #{inspect(src)}" do
        src = unquote(src)
        assert {:ok, once} = Format.format(src)
        assert {:ok, twice} = Format.format(once)
        assert once == twice
      end
    end
  end

  describe "error handling" do
    test "returns {:error, _} for input the tokenizer rejects" do
      assert {:error, _} = Format.format("(+ 1 @@@)")
    end
  end
end

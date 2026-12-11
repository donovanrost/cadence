defmodule Cadence.Platform.ParamsTest do
  use ExUnit.Case, async: true

  alias Cadence.Platform.Params

  describe "blank_to_nil/1" do
    test "keeps non-empty text, whitespace included" do
      assert Params.blank_to_nil("abc") == "abc"
      assert Params.blank_to_nil("  ") == "  "
      assert Params.blank_to_nil(" a ") == " a "
    end

    test "nil, empty text and non-text become nil" do
      assert Params.blank_to_nil(nil) == nil
      assert Params.blank_to_nil("") == nil
      assert Params.blank_to_nil(1) == nil
      assert Params.blank_to_nil([]) == nil
      assert Params.blank_to_nil(%{}) == nil
      assert Params.blank_to_nil(:atom) == nil
    end
  end

  describe "empty_string_to_nil/1" do
    test "empty text becomes nil" do
      assert Params.empty_string_to_nil("") == nil
    end

    test "everything else passes through" do
      assert Params.empty_string_to_nil(nil) == nil
      assert Params.empty_string_to_nil("  ") == "  "
      assert Params.empty_string_to_nil("a") == "a"
      assert Params.empty_string_to_nil(1) == 1
      assert Params.empty_string_to_nil([]) == []
    end
  end

  describe "optional_string!/2" do
    test "nil stays nil and non-empty text stays" do
      assert Params.optional_string!(nil, "bad") == nil
      assert Params.optional_string!("a", "bad") == "a"
      assert Params.optional_string!("  ", "bad") == "  "
    end

    test "empty text and non-text raise with the message" do
      for bad <- ["", 1, :a, [], %{}] do
        assert_raise ArgumentError, "bad", fn -> Params.optional_string!(bad, "bad") end
      end
    end
  end

  describe "maybe_put/3" do
    test "skips nil only" do
      assert Params.maybe_put(%{}, :a, nil) == %{}
      assert Params.maybe_put(%{}, :a, 1) == %{a: 1}
      assert Params.maybe_put(%{}, :a, false) == %{a: false}
      assert Params.maybe_put(%{}, :a, "") == %{a: ""}
      assert Params.maybe_put(%{}, :a, []) == %{a: []}
      assert Params.maybe_put(%{a: 1}, :a, 2) == %{a: 2}
    end
  end
end

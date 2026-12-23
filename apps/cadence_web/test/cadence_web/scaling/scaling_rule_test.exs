defmodule CadenceWeb.Scaling.ScalingRuleTest do
  @moduledoc "The harness's own rule (P1 section 5), on synthetic costs: no database."
  use ExUnit.Case, async: true

  alias CadenceWeb.Scaling

  @worlds %{sizes: {4, 40}, small: 4, large: 40}

  # A cost as a function of the world size.
  defp cost(queries, rows, statements \\ %{"SELECT 1" => 1}),
    do: %{queries: queries, rows: rows, statements: statements, statement_rows: %{}}

  defp check(opts, run), do: Scaling.check(@worlds, opts, run)

  test "a constant endpoint passes" do
    assert :ok = check([endpoint: "GET /x"], fn _n -> cost(10, 20) end)
  end

  test "rows may grow by 8, not 9" do
    assert :ok = check([endpoint: "GET /x"], fn n -> cost(10, 20 + if(n > 4, do: 8, else: 0)) end)

    assert {:error, report} =
             check([endpoint: "GET /x"], fn n -> cost(10, 20 + if(n > 4, do: 9, else: 0)) end)

    assert report =~ "rows: 20 at N1, 29 at N2"
  end

  test "statements must be exactly equal, and the report names the statements that grew" do
    run = fn n ->
      cost(10 + n, 5, %{"SELECT 1" => 1, "SELECT * FROM t WHERE id = $1" => n})
    end

    assert {:error, report} = check([endpoint: "GET /x"], run)
    assert report =~ "statements: 14 at N1, 50 at N2"
    assert report =~ "SELECT * FROM t WHERE id = $1"
    refute report =~ "SELECT 1\n"
  end

  test "an output endpoint may grow linearly, plus 8 rows, and no faster" do
    linear = fn n -> cost(10, 5 + div(n, 4)) end
    assert :ok = check([endpoint: "GET /x", class: :output], linear)
    assert :ok = check([endpoint: "GET /x", class: :output], fn n -> cost(10, n + 8) end)
    assert {:error, _} = check([endpoint: "GET /x", class: :output], fn n -> cost(10, n * n) end)
  end

  test "a page endpoint also needs page 2 to cost what page 1 does" do
    opts = [endpoint: "GET /x", class: :page, limit: 5, page2: fn _n -> cost(11, 9) end]
    assert {:error, report} = check(opts, fn _n -> cost(10, 9) end)
    assert report =~ "page 2 ran 11 statements, page 1 ran 10"
  end

  test "two runs that differ are reported unstable, and the larger is the cost" do
    {:ok, runs} = Agent.start_link(fn -> 0 end)

    run = fn n ->
      if Agent.get_and_update(runs, &{&1, &1 + 1}) in [2, 5],
        do: cost(9, 9),
        else: cost(10, 9 + n)
    end

    assert {:error, report} = check([endpoint: "GET /x"], run)
    assert report =~ "unstable"
  end

  # The rule's own registry: the product's entries come and go as R nodes fix them.
  @registry %{{"GET /known", :spacecraft} => ["QA-1"]}

  describe "known findings are strict" do
    test "a registered endpoint that now scales fails until its entry is removed" do
      assert_raise ExUnit.AssertionError, ~r/now scales; remove its known finding QA-1/, fn ->
        Scaling.assert_scales(
          @worlds,
          [endpoint: "GET /known", quantity: :spacecraft],
          fn _n -> cost(10, 20) end,
          @registry
        )
      end
    end

    test "a registered endpoint that still fails passes the test" do
      assert :ok =
               Scaling.assert_scales(
                 @worlds,
                 [endpoint: "GET /known", quantity: :spacecraft],
                 fn n -> cost(10, n) end,
                 @registry
               )
    end

    test "an unregistered endpoint that fails fails the test" do
      assert_raise ExUnit.AssertionError, ~r/does not scale with spacecraft/, fn ->
        Scaling.assert_scales(@worlds, [endpoint: "GET /new"], fn n -> cost(10, n) end, @registry)
      end
    end

    test "every entry names QA ids" do
      for {_key, ids} <- Scaling.known_findings(), id <- ids, do: assert(id =~ ~r/^QA-\d+$/)
    end
  end
end

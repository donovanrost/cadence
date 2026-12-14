# Self-test for scripts/refactor/move.exs. Run from the worktree root:
#
#   mise exec -- elixir scripts/refactor/move_test.exs
#
# One fixture per reference form. The tool is loaded as a library (PLANES_MOVE_LIB=1 stops it
# from running main).
System.put_env("PLANES_MOVE_LIB", "1")
Code.require_file("move.exs", __DIR__)
ExUnit.start(autorun: true)

defmodule Planes.MoveTest do
  use ExUnit.Case, async: true

  alias Planes.Move.{AliasSort, Hoist, Inventory, Rewrite, Rules}

  @manifest """
  # a comment
  Cadence.Runtime.ProcessNamespace -> Cadence.Data.ProcessNamespace
  Cadence.Notifications.*  →  Cadence.Platform.Notifications.*   # trailing comment
  Cadence.Runtime.*        ->  Cadence.Data.*
  """

  defp rules do
    {:ok, rules} = Rules.parse(@manifest)
    rules
  end

  defp run(text, ext \\ ".ex") do
    {edits, issues} =
      Rewrite.edits(text, %{rules: rules(), pathmap: %{}, relmap: %{}, ext: ext, file: "fixture"})

    {out, overlap} = Rewrite.apply_edits(text, edits)
    {out, issues ++ overlap}
  end

  describe "manifest" do
    test "parses exact and prefix rules, comments and both arrows" do
      r = rules()

      assert r.exact[["Cadence", "Runtime", "ProcessNamespace"]] == [
               "Cadence",
               "Data",
               "ProcessNamespace"
             ]

      assert r.prefix[["Cadence", "Notifications"]] == ["Cadence", "Platform", "Notifications"]
      assert length(r.rules) == 3
    end

    test "derives the test module" do
      assert Rules.resolve(rules(), ["Cadence", "NotificationsTest"]) == [
               "Cadence",
               "Platform",
               "NotificationsTest"
             ]

      assert Rules.resolve(rules(), ["Cadence", "Runtime", "ProcessNamespaceTest"]) == [
               "Cadence",
               "Data",
               "ProcessNamespaceTest"
             ]
    end

    test "longest rule wins, exact beats prefix, children of an exact rule stay" do
      r = rules()

      assert Rules.resolve(r, ~w(Cadence Runtime ProcessNamespace)) ==
               ~w(Cadence Data ProcessNamespace)

      assert Rules.resolve(r, ~w(Cadence Runtime Other Deep)) == ~w(Cadence Data Other Deep)
      assert Rules.resolve(r, ~w(Cadence Runtime)) == ~w(Cadence Data)
      assert Rules.resolve(r, ~w(Cadence RuntimeFoo)) == nil
      assert Rules.resolve(r, ~w(Cadence Other)) == nil
    end

    test "rejects mixed kinds, bad names, duplicates and chains" do
      assert {:error, _} = Rules.parse("A.B.* -> C.D\n")
      assert {:error, _} = Rules.parse("a.b -> C.D\n")
      assert {:error, _} = Rules.parse("A.B -> C.D\nA.B -> E.F\n")
      assert {:error, [chain]} = Rules.parse("A.B -> C.D\nC.D -> E.F\n")
      assert chain =~ "chain"
    end
  end

  describe "references" do
    test "full dotted names, on word boundaries" do
      {out, issues} =
        run("""
        Cadence.Runtime.ProcessNamespace.start()
        Cadence.Runtime.ProcessNamespace.Child.start()
        Cadence.RuntimeFoo.start()
        Foo.Cadence.Runtime.Bar.start()
        %Cadence.Notifications.Thing{}
        """)

      assert issues == []
      assert out =~ "Cadence.Data.ProcessNamespace.start()"
      # the exact rule does not move children, the prefix rule on Runtime does
      assert out =~ "Cadence.Data.ProcessNamespace.Child.start()"
      assert out =~ "Cadence.RuntimeFoo.start()"
      assert out =~ "Foo.Cadence.Runtime.Bar.start()"
      assert out =~ "%Cadence.Platform.Notifications.Thing{}"
    end

    test "Elixir. strings and atoms" do
      {out, _} =
        run(~S"""
        "Elixir.Cadence.Notifications.Mailer"
        :"Elixir.Cadence.Notifications.Mailer"
        String.starts_with?(name, "Elixir.Cadence.Notifications.")
        """)

      assert out =~ ~S|"Elixir.Cadence.Platform.Notifications.Mailer"|
      assert out =~ ~S|:"Elixir.Cadence.Platform.Notifications.Mailer"|
      assert out =~ ~S|"Elixir.Cadence.Platform.Notifications."|
    end

    test "moduledoc and comment mentions" do
      {out, _} =
        run("# see Cadence.Notifications.Mailer\n@moduledoc \"Uses `Cadence.Runtime.X`.\"\n")

      assert out =~ "# see Cadence.Platform.Notifications.Mailer"
      assert out =~ "`Cadence.Data.X`"
    end

    test "alias A.{B, C} groups, kept when the parent stays the same" do
      {out, issues} =
        run("""
        defmodule Foo do
          alias Cadence.Notifications.{Mailer, Sender}
        end
        """)

      assert issues == []
      assert out =~ "alias Cadence.Platform.Notifications.{Mailer, Sender}"
    end

    test "multi-line groups are split when members get different parents" do
      {out, issues} =
        run("""
        defmodule Foo do
          alias Cadence.Runtime.{
            ProcessNamespace,
            Registry,
            Deep.Child
          }
        end
        """)

      assert issues == []
      assert out =~ "alias Cadence.Data.{ProcessNamespace, Registry, Deep.Child}"

      {split, _} = run("alias Cadence.Runtime.{ProcessNamespace, Other}\n")
      assert split =~ "alias Cadence.Data.{ProcessNamespace, Other}"
    end

    test "groups whose members land in different parents are split" do
      {:ok, rules} =
        Rules.parse("Cadence.Mixed.A -> Cadence.Control.A\nCadence.Mixed.B -> Cadence.Data.B\n")

      {edits, issues} =
        Rewrite.edits("  alias Cadence.Mixed.{A, B, C}\n", %{
          rules: rules,
          pathmap: %{},
          relmap: %{},
          ext: ".ex",
          file: "f"
        })

      {out, _} = Rewrite.apply_edits("  alias Cadence.Mixed.{A, B, C}\n", edits)
      assert issues == []
      assert out == "  alias Cadence.Control.A\n  alias Cadence.Data.B\n  alias Cadence.Mixed.C\n"
    end

    test "alias with as:" do
      {out, _} = run("alias Cadence.Notifications.Mailer, as: Mail\nMail.send()\n")
      assert out == "alias Cadence.Platform.Notifications.Mailer, as: Mail\nMail.send()\n"
    end

    test "a short name follows the alias when its last segment changes" do
      {out, issues} =
        run("""
        defmodule Foo do
          alias Cadence.Runtime
          alias Cadence.Runtime.ProcessNamespace

          def go, do: Runtime.Thing.run(ProcessNamespace.new(), %Runtime.Other{})
          # Runtime state is documented elsewhere
        end
        """)

      assert issues == []
      assert out =~ "alias Cadence.Data\n"
      assert out =~ "alias Cadence.Data.ProcessNamespace"
      assert out =~ "Data.Thing.run(ProcessNamespace.new(), %Data.Other{})"
      assert out =~ "# Runtime state is documented elsewhere"
    end

    test "a child that moves elsewhere is written out in full" do
      {:ok, rules} = Rules.parse("Cadence.Parent.Child -> Cadence.Data.Child\n")
      text = "alias Cadence.Parent\nParent.Child.run()\nParent.Other.run()\n"

      {edits, issues} =
        Rewrite.edits(text, %{rules: rules, pathmap: %{}, relmap: %{}, ext: ".ex", file: "f"})

      {out, _} = Rewrite.apply_edits(text, edits)
      assert issues == []
      assert out == "alias Cadence.Parent\nCadence.Data.Child.run()\nParent.Other.run()\n"
    end

    test "Module.concat literals" do
      {out, issues} =
        run("""
        Module.concat([Cadence, Notifications, Mailer])
        Module.concat(["Cadence", "Notifications", "Mailer"])
        Module.safe_concat(Cadence.Notifications, "Mailer")
        Module.concat(__MODULE__, "Reconciler")
        """)

      assert issues == []
      assert out =~ "Module.concat([Cadence, Platform, Notifications, Mailer])"
      assert out =~ ~S|Module.concat(["Cadence", "Platform", "Notifications", "Mailer"])|
      assert out =~ "Module.safe_concat(Cadence.Platform.Notifications.Mailer)"
      assert out =~ ~S|Module.concat(__MODULE__, "Reconciler")|
    end

    test "an unresolvable Module.concat is reported" do
      {_, issues} = run("Module.concat([Cadence, Notifications, name])\n")
      assert [{:error, 1, msg}] = issues
      assert msg =~ "Module.concat"
    end

    test "file paths in text" do
      text =
        "see apps/cadence/lib/cadence/runtime/a.ex and lib/cadence/runtime/a.ex, not xapps/cadence/lib/cadence/runtime/a.ex\n"

      pathmap = %{"apps/cadence/lib/cadence/runtime/a.ex" => "apps/cadence/lib/cadence/data/a.ex"}
      relmap = %{"lib/cadence/runtime/a.ex" => "lib/cadence/data/a.ex"}

      edits =
        Rewrite.edits(text, %{
          rules: rules(),
          pathmap: pathmap,
          relmap: relmap,
          ext: ".md",
          file: "f"
        })
        |> elem(0)

      {out, _} = Rewrite.apply_edits(text, edits)

      assert out ==
               "see apps/cadence/lib/cadence/data/a.ex and lib/cadence/data/a.ex, not xapps/cadence/lib/cadence/runtime/a.ex\n"
    end

    test "replaying already-moved text changes nothing" do
      text =
        "alias Cadence.Platform.Notifications.{Mailer, Sender}\nCadence.Data.ProcessNamespace.start()\n"

      {out, issues} = run(text)
      assert out == text
      assert issues == []
    end
  end

  describe "credo follow-ups" do
    defp full(text, manifest) do
      {:ok, rules} = Rules.parse(manifest)
      opts = %{rules: rules, pathmap: %{}, relmap: %{}, ext: ".ex", file: "f"}
      {edits, _} = Rewrite.edits(text, opts)
      {moved, _} = Rewrite.apply_edits(text, edits)
      {hoisted, issues} = Hoist.run(moved, text, "f")
      {AliasSort.run(text, hoisted), issues}
    end

    test "a call through a name that grew to three segments gets an alias, in order" do
      {out, issues} =
        full(
          """
          defmodule Foo do
            @moduledoc false
            alias Cadence.Accounts
            alias Cadence.Zeta

            def all, do: Cadence.Repo.all(Accounts)
            def one, do: Cadence.Repo.one(Zeta)
          end
          """,
          "Cadence.Repo -> Cadence.Platform.Repo\n"
        )

      assert issues == []

      assert out == """
             defmodule Foo do
               @moduledoc false
               alias Cadence.Accounts
               alias Cadence.Platform.Repo
               alias Cadence.Zeta

               def all, do: Repo.all(Accounts)
               def one, do: Repo.one(Zeta)
             end
             """
    end

    test "a module without aliases gets one after its directives" do
      {out, issues} =
        full(
          """
          defmodule Foo do
            @moduledoc false
            use Bar

            # explains all
            def all, do: Cadence.Repo.all(X)
          end
          """,
          "Cadence.Repo -> Cadence.Platform.Repo\n"
        )

      assert issues == []

      assert out == """
             defmodule Foo do
               @moduledoc false
               use Bar

               alias Cadence.Platform.Repo

               # explains all
               def all, do: Repo.all(X)
             end
             """
    end

    test "hoisting: grown names get an alias, names already inline do not, clashes are reported" do
      {out, issues} =
        full(
          "defmodule Foo do\n  def a, do: Cadence.A.run()\nend\n",
          "Cadence.A -> Cadence.Platform.A\n"
        )

      assert issues == []
      assert out =~ "alias Cadence.Platform.A\n"
      assert out =~ "def a, do: A.run()"

      # the name was already called inline before the move: not hoisted
      {same, _} =
        full(
          "defmodule Foo do\n  def a, do: Cadence.A.B.run()\n  def b, do: Cadence.C.B.run()\nend\n",
          "Cadence.A.B -> Cadence.C.B\n"
        )

      assert same =~ "Cadence.C.B.run()"

      {_, issues} =
        full(
          "defmodule Foo do\n  def a, do: Cadence.Repo.all(Repo.x())\nend\n",
          "Cadence.Repo -> Cadence.Platform.Repo\n"
        )

      assert [{:error, 2, msg}] = issues
      assert msg =~ "cannot alias"
    end

    test "touched alias blocks are sorted, untouched ones are not" do
      old = "alias B\nalias A\n\nalias Cadence.Runtime.Z\nalias Cadence.Y\n"
      new = "alias B\nalias A\n\nalias Cadence.Data.Z\nalias Cadence.Y\n"

      assert AliasSort.run(old, new) ==
               "alias B\nalias A\n\nalias Cadence.Data.Z\nalias Cadence.Y\n"

      new2 = "alias B\nalias A\n\nalias Cadence.Platform.Z\nalias Cadence.Alpha\n"

      assert AliasSort.run(
               "alias B\nalias A\n\nalias Cadence.Runtime.Z\nalias Cadence.Alpha\n",
               new2
             ) ==
               "alias B\nalias A\n\nalias Cadence.Alpha\nalias Cadence.Platform.Z\n"
    end
  end

  describe "inventory" do
    test "nested modules and the first top-level module" do
      {:ok, ast} =
        Code.string_to_quoted("""
        defmodule A.B do
          defmodule Inner do
          end

          defmodule __MODULE__.Other do
          end
        end

        defmodule A.C do
        end
        """)

      mods = Inventory.modules_of(ast)
      assert Enum.map(mods, & &1.segs) == [~w(A B), ~w(A B Inner), ~w(A B Other), ~w(A C)]
      assert Enum.map(mods, & &1.parent) == [nil, ~w(A B), ~w(A B), nil]
    end
  end
end

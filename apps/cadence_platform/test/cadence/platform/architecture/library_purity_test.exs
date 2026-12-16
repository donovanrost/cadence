defmodule Cadence.Platform.Architecture.LibraryPurityTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.{LibraryPurity, SourceSize}

  defp rules(source, path \\ "packages/x/lib/x.ex", forbidden \\ MapSet.new()) do
    source |> LibraryPurity.check_source(path, forbidden) |> Enum.map(& &1.rule) |> Enum.sort()
  end

  test "a pure module has no findings" do
    source = """
    defmodule Cadence.Catalog.Pure do
      alias Cadence.Catalog.Registry

      def run(x), do: Registry.fetch(x) |> Enum.map(&String.upcase/1) |> :crypto.hash(:sha256)
      def send(a, b), do: {a, b}
    end
    """

    assert rules(source) == []
  end

  test "flags Repo, Ecto and schemas" do
    source = """
    defmodule Cadence.Catalog.Bad do
      use Ecto.Schema
      def go, do: Cadence.Platform.Repo.all(nil)
    end
    """

    assert :ecto in rules(source)
    assert :repo in rules(source)
  end

  test "flags processes, ETS, PubSub and Application env" do
    assert :process in rules("defmodule A.B do\n  use GenServer\nend\n")
    assert :process in rules("defmodule A.B do\n  def f, do: spawn(fn -> :ok end)\nend\n")
    assert :process in rules("defmodule A.B do\n  def f, do: send(self(), :x)\nend\n")
    assert :process in rules("defmodule A.B do\n  def f, do: :erlang.spawn(fn -> :ok end)\nend\n")
    assert :ets in rules("defmodule A.B do\n  def f, do: :ets.new(:t, [])\nend\n")

    assert :pubsub in rules(
             "defmodule A.B do\n  def f, do: Phoenix.PubSub.subscribe(A, \"t\")\nend\n"
           )

    assert :application_env in rules(
             "defmodule A.B do\n  def f, do: Application.get_env(:a, :b)\nend\n"
           )

    assert :application_env in rules(
             "defmodule A.B do\n  alias Application, as: App\n  @x App.compile_env(:a, :b)\nend\n"
           )
  end

  test "erlang arithmetic is not a process call" do
    assert rules("defmodule A.B do\n  def f(x), do: :erlang.float_to_binary(x)\nend\n") == []
  end

  test "an aliased name is not the Elixir module of the same last segment" do
    assert rules("defmodule A.B do\n  alias A.Task\n  def f, do: Task.run()\nend\n") == []
    assert :process in rules("defmodule A.B do\n  def f, do: Task.async(fn -> 1 end)\nend\n")
  end

  test "persistent_term is allowed only as get and put in the Ids boot nonce" do
    source = """
    defmodule Cadence.Boundary.Ids do
      def a, do: :persistent_term.get({__MODULE__, :boot}, nil)
      def b, do: :persistent_term.put({__MODULE__, :boot}, 1)
      def c, do: :persistent_term.erase({__MODULE__, :boot})
    end
    """

    ids = "packages/cadence_boundary/lib/cadence/boundary/ids.ex"
    assert rules(source, ids) == [:persistent_term]

    assert rules(source, "packages/x/lib/other.ex") == [
             :persistent_term,
             :persistent_term,
             :persistent_term
           ]
  end

  test "flags app modules and layer-named modules" do
    forbidden =
      MapSet.new(["Cadence.Contacts", "Cadence.Contacts.Schedule.Contracts.ScheduledContact"])

    assert :app_module in rules(
             "defmodule A.B do\n  def f, do: Cadence.Contacts.Schedule.Contracts.ScheduledContact\nend\n",
             "p.ex",
             forbidden
           )

    assert :app_module in rules(
             "defmodule A.B do\n  alias Cadence.Contacts\n  def f, do: Contacts.ScheduledContact\nend\n",
             "p.ex",
             forbidden
           )

    assert rules("defmodule Cadence.Platform.Thing do\nend\n") == [:layer_name]
    assert rules("defmodule Cadence.Boundary.Thing do\nend\n") == []
  end

  test "the packages in the repository are pure" do
    root = SourceSize.repo_root!()
    assert LibraryPurity.scan(root) == []
  end
end

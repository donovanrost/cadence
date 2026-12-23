defmodule CadenceWeb.Console.ShellTest do
  # Reads and writes the :console and :console_faro application env, so it cannot run concurrently.
  use ExUnit.Case, async: false
  @moduletag :tmp_dir

  alias CadenceWeb.Console.Shell

  @index "<!doctype html><html><head><title>Cadence</title></head><body><div id=\"app\"></div></body></html>"

  setup %{tmp_dir: dir} do
    index_path = Path.join(dir, "index.html")
    File.write!(index_path, @index)
    previous = Application.get_env(:cadence_web, :console)
    previous_faro = Application.get_env(:cadence_web, :console_faro)
    Application.put_env(:cadence_web, :console, index_path: index_path)
    Application.delete_env(:cadence_web, :console_faro)

    on_exit(fn ->
      restore(:console, previous)
      restore(:console_faro, previous_faro)
    end)
  end

  defp restore(key, nil), do: Application.delete_env(:cadence_web, key)
  defp restore(key, value), do: Application.put_env(:cadence_web, key, value)

  defp faro_tag(html) do
    case Regex.run(~r/<meta name="cadence-faro" content="([^"]*)">/, html) do
      [_, content] -> unescape(content)
      nil -> nil
    end
  end

  defp unescape(content) do
    content
    |> String.replace("&quot;", "\"")
    |> String.replace("&amp;", "&")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&#39;", "'")
  end

  test "injects no Faro tag when Faro is not configured (production)" do
    assert {:ok, html} = Shell.render("token")
    assert html =~ ~s(<meta name="csrf-token" content="token">)
    refute html =~ "cadence-faro"
    assert faro_tag(html) == nil
  end

  test "injects the Faro tag with its settings when configured" do
    Application.put_env(:cadence_web, :console_faro,
      url: "http://127.0.0.1:12347/collect",
      environment: "development",
      sample_rate: 0.25,
      stack: "qa_f2b__10"
    )

    assert {:ok, html} = Shell.render("token")
    assert html =~ ~s(<meta name="csrf-token" content="token">)

    assert %{
             "url" => "http://127.0.0.1:12347/collect",
             "app" => "cadence-console",
             "environment" => "development",
             "stack" => "qa_f2b__10",
             "sampleRate" => 0.25
           } = html |> faro_tag() |> Jason.decode!()

    assert html =~ ~r/<meta name="cadence-faro"[^>]*><\/head>/
  end

  test "escapes the tag content and sends a null stack when none is set" do
    Application.put_env(:cadence_web, :console_faro,
      url: "http://host/collect?a=1&b=\"2\"",
      sample_rate: 1.0
    )

    assert {:ok, html} = Shell.render("token")
    refute html =~ ~s(b="2")
    assert html =~ "&quot;"

    assert %{"stack" => nil, "environment" => "development"} =
             html |> faro_tag() |> Jason.decode!()
  end
end

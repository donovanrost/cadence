defmodule Cadence.Attention.Issues.Registry do
  @moduledoc """
  The registered attention sources, actors and directory, read from the composition's config
  (`:attention_sources`, `:attention_actors`, `:attention_directory` under `:cadence_attention`).
  """

  @doc "Every registered source module, in registration order."
  @spec sources() :: [module()]
  def sources, do: Application.get_env(:cadence_attention, :attention_sources, [])

  @doc "Every registered actor module."
  @spec actors() :: [module()]
  def actors, do: Application.get_env(:cadence_attention, :attention_actors, [])

  @doc "The registered spacecraft directory, or nil."
  @spec directory() :: module() | nil
  def directory, do: Application.get_env(:cadence_attention, :attention_directory)

  @doc "The source module registered under `name`."
  @spec source(String.t()) :: {:ok, module()} | :error
  def source(name) do
    case Enum.find(sources(), &(&1.source() == name)) do
      nil -> :error
      module -> {:ok, module}
    end
  end

  @doc "The actor module serving the source `name`."
  @spec actor(String.t()) :: {:ok, module()} | :error
  def actor(name) do
    case Enum.find(actors(), &(name in &1.sources())) do
      nil -> :error
      module -> {:ok, module}
    end
  end
end

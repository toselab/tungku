defmodule ExampleElixirMix.MixProject do
  use Mix.Project

  def project do
    [app: :example_elixir_mix, version: "0.1.0", elixir: "~> 1.18", deps: []]
  end

  def application do
    [extra_applications: [:logger, :crypto], mod: {ExampleElixirMix, []}]
  end
end

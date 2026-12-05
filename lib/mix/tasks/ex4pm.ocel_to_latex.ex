defmodule Mix.Tasks.Ex4pm.OcelToLatex do
  @moduledoc """
  Exports publication-ready LaTeX tables from an IEEE OCEL 2.0 NDJSON file.

  ## Usage

      mix ex4pm.ocel_to_latex [path_to_ocel_ndjson] [--output path/to/output.tex]

  ## Example

      mix ex4pm.ocel_to_latex path/to/ocel.ndjson --output docs/thesis/chapters/generated_ocel_benchmark_tables.tex
  """

  use Mix.Task

  @shortdoc "Exports IEEE OCEL 2.0 benchmark metrics to LaTeX tables"

  @impl Mix.Task
  def run(args) do
    {opts, positional, _} =
      OptionParser.parse(args,
        switches: [output: :string],
        aliases: [o: :output]
      )

    input_path =
      case positional do
        [path | _] -> path
        [] -> Mix.raise("usage: mix ex4pm.ocel_to_latex <ocel.ndjson> [--output FILE]")
      end

    output_path =
      Keyword.get(opts, :output, "docs/thesis/chapters/generated_ocel_benchmark_tables.tex")

    Mix.shell().info("==> Ingesting IEEE OCEL 2.0 log: #{input_path}")

    case Ex4pmEngine.OcelToLatex.export_latex(input_path, output: output_path) do
      {:ok, content} ->
        Mix.shell().info("==> Successfully generated LaTeX tables at: #{output_path}")
        Mix.shell().info("==> Output byte size: #{byte_size(content)} bytes")

      {:error, {:path_outside_roots, path}} ->
        Mix.raise("ex4pm.ocel_to_latex: path outside project root refused: #{path}")

      {:error, {:write_failed, reason}} ->
        Mix.raise("ex4pm.ocel_to_latex: write failed: #{inspect(reason)}")

      {:error, reason} ->
        Mix.raise("ex4pm.ocel_to_latex failed: #{inspect(reason)}")
    end
  end
end

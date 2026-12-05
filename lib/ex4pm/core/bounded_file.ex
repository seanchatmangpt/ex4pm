defmodule Ex4pm.Core.BoundedFile do
  @moduledoc """
  Bounded regular-file read returning typed refusals instead of raising.

  The path is `lstat`ed first: a non-regular file (directory, symlink, device,
  FIFO) is refused `:non_regular_file_refused`, a file larger than the byte
  bound is refused `:file_too_large` before any byte is read, and any other
  failure is `:file_read_failed` with the posix reason in `details.reason`.
  Extracted from `Ex4pm.Information.Handlers` so every file-to-bytes edge
  shares one bound.

  ## Examples

      iex> {:error, %Ex4pm.Refusal{code: code}} = Ex4pm.Core.BoundedFile.read("/nonexistent/ex4pm")
      iex> code
      :file_read_failed
  """

  alias Ex4pm.Refusal

  @default_max_bytes 67_108_864

  @doc "Default byte bound (64 MiB)."
  @spec default_max_bytes() :: pos_integer()
  def default_max_bytes, do: @default_max_bytes

  @spec read(String.t(), pos_integer()) :: {:ok, binary()} | {:error, Refusal.t()}
  def read(path, max_bytes \\ @default_max_bytes)
      when is_binary(path) and is_integer(max_bytes) and max_bytes > 0 do
    expanded = Path.expand(path)

    with {:ok, stat} <- File.lstat(expanded),
         :ok <- regular_file(stat, expanded),
         :ok <- bounded(stat, expanded, max_bytes),
         {:ok, bytes} <- read_capped(expanded, max_bytes) do
      {:ok, bytes}
    else
      {:error, %Refusal{} = refusal} ->
        {:error, refusal}

      {:error, reason} ->
        {:error,
         Refusal.new(:file_read_failed, "file could not be read",
           details: %{path: expanded, reason: reason}
         )}
    end
  end

  # Reads at most max+1 bytes so a file that grew after lstat is still refused.
  defp read_capped(path, max) do
    case File.open(path, [:read, :raw, :binary]) do
      {:ok, io} ->
        try do
          case :file.read(io, max + 1) do
            {:ok, bytes} when byte_size(bytes) > max ->
              {:error, too_large(path, byte_size(bytes), max)}

            {:ok, bytes} ->
              {:ok, bytes}

            :eof ->
              {:ok, ""}

            {:error, reason} ->
              {:error, reason}
          end
        after
          File.close(io)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp regular_file(%File.Stat{type: :regular}, _path), do: :ok

  defp regular_file(%File.Stat{type: type}, path) do
    {:error,
     Refusal.new(:non_regular_file_refused, "file source must be a regular file",
       details: %{path: path, type: type}
     )}
  end

  defp bounded(%File.Stat{size: size}, _path, max) when size <= max, do: :ok

  defp bounded(%File.Stat{size: size}, path, max), do: {:error, too_large(path, size, max)}

  defp too_large(path, size, max) do
    Refusal.new(:file_too_large, "file exceeds the admitted byte bound",
      details: %{path: path, bytes: size, maximum: max}
    )
  end
end

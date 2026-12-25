{ pkgs, ... }:
{
  services.ollama = {
    enable = true;
    package = pkgs.ollama-vulkan;
    loadModels = [
      "qwen2.5:7b"
      "qwen3.5:4b"
      "granite4:tiny-h"
      # Open WebUI's RAG embedding model — keeps SentenceTransformers out of
      # the web workers
      "nomic-embed-text"
    ];
    environmentVariables = {
      # Ollama skips integrated GPUs unless told otherwise
      OLLAMA_IGPU_ENABLE = "1";
      # Chat and embedding models together, so RAG doesn't evict the chat model
      OLLAMA_MAX_LOADED_MODELS = "2";
      OLLAMA_NUM_PARALLEL = "2";
      OLLAMA_KEEP_ALIVE = "1h";
      # The default jumps to 32768 once the iGPU's shared RAM counts as VRAM
      OLLAMA_CONTEXT_LENGTH = "8192";
    };
  };

  services.caddy.virtualHosts."ollama.rucaslab.com" = {
    extraConfig = ''
      # Ollama answers 403 to any Host that isn't local
      reverse_proxy :11434 {
        header_up Host localhost:11434
      }
      encode zstd gzip
      tls {
        dns cloudflare {$CLOUDFLARE_API_TOKEN}
      }
      import access-log
    '';
  };

  hardware.graphics = {
    enable = true;
    extraPackages = [
      pkgs.intel-media-driver
      pkgs.intel-compute-runtime
      pkgs.vulkan-loader
    ];
  };
}

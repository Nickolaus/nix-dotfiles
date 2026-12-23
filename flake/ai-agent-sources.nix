{ flake }:

{
  # Typed registry for AI-owned flake inputs.
  #
  # Nix flakes require top-level inputs to be declared statically in flake.nix,
  # so this file does not declare inputs. It gives catalog and feature modules a
  # single purpose-oriented place to resolve pinned skill, MCP, and tool sources.
  skills = {
    caveman = flake.inputs.caveman;
    gstack = flake.inputs.gstack;
    mattpocock-skills = flake.inputs.mattpocock-skills;
    i-have-adhd = flake.inputs.i-have-adhd;
    karpathy-skills = flake.inputs.karpathy-skills;
    diagram-design = flake.inputs.diagram-design;
    nickolaus-skills = flake.inputs.nickolaus-skills;
  };

  mcps = {
    codebase-memory = flake.inputs.codebase-memory-mcp;
    serena = flake.inputs.serena;
  };

  # How rendered text names a file it embeds from a pinned input: the input and its locked
  # revision, never the store path. A store path changes with every rebuild of the source,
  # says nothing a reader can look up, and must not reach the native Windows bundle
  # (aiAgentsLib.windowsDeniedReferences).
  provenance = inputName: relPath:
    "${relPath} of the pinned `${inputName}` flake input (rev ${flake.inputs.${inputName}.shortRev or "unknown"})";
}

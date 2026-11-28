# Digital IC Timing Skills for Claude

Three Claude skills covering static timing analysis, synthesis optimization and
place-and-route timing closure for digital IC design. Each skill is a single `SKILL.md`
that Claude loads automatically when a request matches its description.

| Skill | Use it for |
|---|---|
| `sta-timing-constraints` | Writing and checking SDC constraints (clocks, generated/virtual clocks, I/O delays, loads and drivers, multi-clock, false/multicycle paths) and reading timing reports |
| `synthesis-timing-optimization` | RTL coding for synthesis, compile options, path groups, retiming, congestion analysis, netlist handoff to layout |
| `physical-design-timing-closure` | Layout flow: data setup, floorplan and power grid, placement, CTS and hold fixing, routing, chip finishing |

The skills reference each other, so asking about one stage pulls in the related stage when needed.

## Install

### Claude Code: all projects (personal skills)

Copy the three skill folders into `~/.claude/skills/`.

Windows (PowerShell, from this folder):

```powershell
powershell -ExecutionPolicy Bypass -File .\install_skills.ps1
```

macOS / Linux:

```bash
mkdir -p ~/.claude/skills
cp -r sta-timing-constraints synthesis-timing-optimization physical-design-timing-closure ~/.claude/skills/
```

### Claude Code: one project only

Copy the folders into `<project>/.claude/skills/` instead.

### Claude app (claude.ai)

Zip each skill folder and upload it in the Skills section of Settings.

Start a new session after installing so the skills are loaded.

## Usage

Ask normally; the matching skill is picked up from its description. Examples:

- "Write an SDC for a 100 MHz design with an async reset and a divided-by-2 clock."
- "Here is my timing report, why is the reg-to-reg path not being optimized?"
- "Which compile options should I use for a timing-critical design with a pipeline block?"
- "My congestion report shows Max overflow 13 and 2.7 % GRC overflow. Is that a problem?"
- "Hold violations everywhere after CTS. What did I miss?"

You can also call a skill by name, e.g. `/sta-timing-constraints`.

## Notes

- Commands use Synopsys syntax (Design Compiler, IC Compiler, PrimeTime). SDC and the timing
  concepts are tool-independent, so the skills still help with other tools (e.g. OpenSTA,
  OpenROAD-based flows). Check exact command and option names against the tool and version you use.
- Content is condensed from the Synopsys Design Compiler 1 (2010.12) and IC Compiler 1
  (2010.03) workshop material. Some command names may have changed in newer releases.
- Thresholds in the skills (e.g. critical range at most 10 % of the period, congestion max
  overflow around 10) are rules of thumb from that material, not hard limits.
- These are study notes, not official Synopsys documentation.

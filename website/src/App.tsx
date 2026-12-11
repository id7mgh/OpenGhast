import { useEffect, useState } from "react";
import { Button, buttonVariants } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Separator } from "@/components/ui/separator";
import { cn } from "@/lib/utils";

const REPO_URL = "https://github.com/id7mgh/OpenGhast";
const RELEASES_URL = "https://github.com/id7mgh/OpenGhast/releases/latest";
const OLD_BRANCH_URL = "https://github.com/id7mgh/OpenGhast/tree/old";

const CAPABILITIES = [
  {
    title: "Native Rust & Win32 Engine",
    detail:
      "Runs as a single standalone Windows executable with direct Registry, ICMP Path MTU, QoS policy, and adapter controls. No browser runtime or background bloat.",
  },
  {
    title: "Full Baseline Rollback",
    detail:
      "Captures your exact Windows TCP/IP, netsh, QoS, and adapter settings before modifying anything. Stopping or uninstalling restores your original state.",
  },
  {
    title: "Presets & Config Compatibility",
    detail:
      "Import and export JSON or INI presets, switch profiles with one click, and migrate existing local configs without losing your values.",
  },
  {
    title: "Installed or Portable",
    detail:
      "Install with Start Menu shortcuts, startup task, and system tray support, or drop openghast-portable.txt beside the executable for a portable setup.",
  },
];

const SAMPLE_PRESET = `{
  "name": "Low Latency",
  "config": {
    "smartPackets": true,
    "latency": 1,
    "responsiveness": 100,
    "tuning": "disabled",
    "connectionType": "fiber",
    "congestionProvider": "newreno",
    "mtu": 0
  }
}`;

export default function App() {
  const [dark, setDark] = useState(true);
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    document.documentElement.classList.toggle("dark", dark);
  }, [dark]);

  const copyPreset = async () => {
    try {
      await navigator.clipboard.writeText(SAMPLE_PRESET);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      setCopied(false);
    }
  };

  return (
    <div className="min-h-screen bg-background text-foreground">
      {/* Header */}
      <header className="sticky top-0 z-20 border-b border-border bg-background/95">
        <div className="mx-auto flex h-16 max-w-5xl items-center justify-between px-4 sm:px-6">
          <a
            href="#top"
            className="flex items-center gap-2.5 text-base font-semibold tracking-tight text-foreground"
          >
            <img
              src="/app-logo.png"
              alt="OpenGhast logo"
              width={28}
              height={28}
              className="h-7 w-7 object-contain"
            />
            <span>OpenGhast</span>
          </a>

          <nav
            aria-label="Primary"
            className="hidden items-center gap-6 text-sm text-muted-foreground sm:flex"
          >
            <a href="#features" className="transition-colors hover:text-foreground">
              Features
            </a>
            <a href="#why" className="transition-colors hover:text-foreground">
              Why OpenGhast
            </a>
            <a
              href={REPO_URL}
              target="_blank"
              rel="noreferrer"
              className="transition-colors hover:text-foreground"
            >
              GitHub
            </a>
          </nav>

          <div className="flex items-center gap-2">
            <Button
              type="button"
              variant="ghost"
              size="sm"
              aria-label={dark ? "Switch to light mode" : "Switch to dark mode"}
              onClick={() => setDark((prev) => !prev)}
            >
              {dark ? "Light" : "Dark"}
            </Button>
            <a
              href={RELEASES_URL}
              target="_blank"
              rel="noreferrer"
              className={cn(buttonVariants({ variant: "default", size: "sm" }))}
            >
              Download
            </a>
          </div>
        </div>
      </header>

      <main id="top">
        {/* Hero */}
        <section className="mx-auto max-w-5xl px-4 pb-16 pt-14 sm:px-6 sm:pt-20">
          <div className="mx-auto max-w-2xl text-center">
            <h1 className="text-3xl font-bold tracking-tight text-foreground sm:text-5xl">
              Windows network tuning, open source and free.
            </h1>
            <p className="mt-4 text-base leading-relaxed text-muted-foreground sm:text-lg">
              OpenGhast is a 100% Rust desktop alternative to Ghast.io for tuning
              Windows TCP/IP, MTU, congestion control, and QoS settings with safe
              one-click rollback.
            </p>
            <div className="mt-8 flex flex-wrap items-center justify-center gap-3">
              <a
                href={RELEASES_URL}
                target="_blank"
                rel="noreferrer"
                className={cn(buttonVariants({ variant: "default", size: "default" }))}
              >
                Download for Windows
              </a>
              <a
                href={REPO_URL}
                target="_blank"
                rel="noreferrer"
                className={cn(buttonVariants({ variant: "outline", size: "default" }))}
              >
                View Source on GitHub
              </a>
            </div>
          </div>

          <div className="mt-12 overflow-hidden rounded-xl border border-border bg-card shadow-lg">
            <img
              src="/ui-preview.png"
              alt="OpenGhast desktop application interface showing Settings tab"
              width={820}
              height={600}
              fetchPriority="high"
              className="block h-auto w-full"
            />
          </div>
        </section>

        <Separator />

        {/* Capabilities + Preset Preview */}
        <section
          id="features"
          className="mx-auto max-w-5xl px-4 py-16 sm:px-6 sm:py-20"
        >
          <div className="grid gap-10 lg:grid-cols-12 lg:items-start">
            <div className="space-y-8 lg:col-span-7">
              <div>
                <h2 className="text-2xl font-semibold tracking-tight text-foreground sm:text-3xl">
                  Built for speed and reversibility
                </h2>
                <p className="mt-2 text-sm leading-relaxed text-muted-foreground sm:text-base">
                  Every setting writes directly through native Windows APIs and is
                  recorded in a local rollback snapshot before changes take effect.
                </p>
              </div>

              <dl className="space-y-6">
                {CAPABILITIES.map((item) => (
                  <div
                    key={item.title}
                    className="border-t border-border pt-5 first:border-t-0 first:pt-0"
                  >
                    <dt className="text-base font-semibold text-foreground">
                      {item.title}
                    </dt>
                    <dd className="mt-1.5 text-sm leading-relaxed text-muted-foreground">
                      {item.detail}
                    </dd>
                  </div>
                ))}
              </dl>
            </div>

            <div className="lg:col-span-5">
              <Card>
                <CardContent className="space-y-4">
                  <div className="flex items-center justify-between gap-3">
                    <div>
                      <h3 className="text-sm font-semibold text-foreground">
                        Portable JSON Presets
                      </h3>
                      <p className="text-xs text-muted-foreground">
                        Share and import profiles in one click.
                      </p>
                    </div>
                    <Button
                      type="button"
                      variant="outline"
                      size="sm"
                      onClick={copyPreset}
                    >
                      {copied ? "Copied" : "Copy"}
                    </Button>
                  </div>
                  <pre className="overflow-x-auto rounded-md border border-border bg-muted p-4 text-xs leading-relaxed text-foreground">
                    <code>{SAMPLE_PRESET}</code>
                  </pre>
                  <p className="text-xs leading-relaxed text-muted-foreground">
                    Supports JSON arrays, single preset objects, and legacy INI
                    preset files.
                  </p>
                </CardContent>
              </Card>
            </div>
          </div>
        </section>

        <Separator />

        {/* Why OpenGhast */}
        <section
          id="why"
          className="mx-auto max-w-3xl px-4 py-16 sm:px-6 sm:py-20"
        >
          <h2 className="text-2xl font-semibold tracking-tight text-foreground sm:text-3xl">
            Why OpenGhast?
          </h2>
          <p className="mt-4 text-base leading-7 text-muted-foreground sm:text-lg">
            I built OpenGhast after my experience as a paying user before the
            relaunch. The older program was discontinued, and existing users had
            to pay again for the new release. Tools for basic Windows network
            settings should remain open source, free to use, and always
            available.
          </p>
        </section>
      </main>

      {/* Footer */}
      <footer className="border-t border-border">
        <div className="mx-auto flex max-w-5xl flex-col gap-4 px-4 py-8 text-sm text-muted-foreground sm:flex-row sm:items-center sm:justify-between sm:px-6">
          <div className="space-y-1">
            <p className="text-foreground font-medium">OpenGhast (MIT License)</p>
            <p className="text-xs text-muted-foreground">
              OpenGhast is an independent open-source project and is not
              affiliated with Ghast.io.
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-5 text-sm">
            <a
              href={REPO_URL}
              target="_blank"
              rel="noreferrer"
              className="hover:text-foreground"
            >
              GitHub
            </a>
            <a
              href={RELEASES_URL}
              target="_blank"
              rel="noreferrer"
              className="hover:text-foreground"
            >
              Releases
            </a>
            <a
              href={OLD_BRANCH_URL}
              target="_blank"
              rel="noreferrer"
              className="hover:text-foreground"
            >
              Legacy Batch (old)
            </a>
          </div>
        </div>
      </footer>
    </div>
  );
}

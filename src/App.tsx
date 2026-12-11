import { useEffect, useState } from "react";
import { Button, buttonVariants } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { Separator } from "@/components/ui/separator";
import { cn } from "@/lib/utils";

const REPO_URL = "https://github.com/id7mgh/OpenGhast";
const RELEASES_URL = "https://github.com/id7mgh/OpenGhast/releases/latest";
const OLD_BRANCH_URL = "https://github.com/id7mgh/OpenGhast/tree/old";

const FEATURES = [
  {
    title: "Small and fast",
    detail:
      "One lightweight Windows app. No extra runtimes, no accounts, and nothing slowing down your PC.",
  },
  {
    title: "Safe one-click undo",
    detail:
      "Saves your original Windows network settings before changing anything. Click Stop or Uninstall to put everything back.",
  },
  {
    title: "Easy presets",
    detail:
      "Use built-in profiles or create your own. Export and share your settings with friends in seconds.",
  },
  {
    title: "Install or portable",
    detail:
      "Install it normally with shortcuts and system tray support, or keep it portable inside any folder.",
  },
];

const HOW_IT_WORKS = [
  {
    step: "1",
    title: "Download and open",
    detail: "Run OpenGhast.exe and choose Install or Portable mode.",
  },
  {
    step: "2",
    title: "Pick your settings",
    detail: "Adjust sliders yourself or apply a ready-made preset.",
  },
  {
    step: "3",
    title: "Click Run",
    detail: "Apply your settings, or click Stop anytime to restore Windows defaults.",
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
      <header className="sticky top-0 z-20 border-b border-border bg-background/95 backdrop-blur-sm">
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
            <a href="#how" className="transition-colors hover:text-foreground">
              How it works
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
              Simple, free Windows network tuning.
            </h1>
            <p className="mt-4 text-base leading-relaxed text-muted-foreground sm:text-lg">
              OpenGhast is a free, open-source alternative to Ghast.io. Adjust your
              Windows network settings for lower delay, save presets, and undo
              everything in one click.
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
                View on GitHub
              </a>
            </div>
            <p className="mt-3 text-xs text-muted-foreground">
              Windows 10 and 11. Free and open source. No sign-in required.
            </p>
          </div>

          <div className="mt-12 overflow-hidden rounded-xl border border-border bg-card shadow-lg">
            <img
              src="/ui-preview.png"
              alt="OpenGhast Windows app showing the Settings screen"
              width={840}
              height={680}
              fetchPriority="high"
              className="block h-auto w-full"
            />
          </div>
        </section>

        <Separator />

        {/* Features + Preset Preview */}
        <section
          id="features"
          className="mx-auto max-w-5xl px-4 py-16 sm:px-6 sm:py-20"
        >
          <div className="grid gap-10 lg:grid-cols-12 lg:items-start">
            <div className="space-y-8 lg:col-span-7">
              <div>
                <h2 className="text-2xl font-semibold tracking-tight text-foreground sm:text-3xl">
                  Easy to use, easy to undo
                </h2>
                <p className="mt-2 text-sm leading-relaxed text-muted-foreground sm:text-base">
                  Change your Windows network settings without digging through menus
                  or commands, and go back to default anytime.
                </p>
              </div>

              <dl className="space-y-6">
                {FEATURES.map((item) => (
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
                        Shareable Presets
                      </h3>
                      <p className="text-xs text-muted-foreground">
                        Import or export your setup in one click.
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
                    Works with standard JSON presets and older INI preset files.
                  </p>
                </CardContent>
              </Card>
            </div>
          </div>
        </section>

        <Separator />

        {/* How it works */}
        <section
          id="how"
          className="mx-auto max-w-5xl px-4 py-16 sm:px-6 sm:py-20"
        >
          <div className="max-w-xl">
            <h2 className="text-2xl font-semibold tracking-tight text-foreground sm:text-3xl">
              Get started in 3 steps
            </h2>
            <p className="mt-2 text-sm leading-relaxed text-muted-foreground sm:text-base">
              No setup wizard or complicated configuration needed.
            </p>
          </div>
          <div className="mt-8 grid gap-6 sm:grid-cols-3">
            {HOW_IT_WORKS.map((item) => (
              <Card key={item.step}>
                <CardContent className="space-y-2">
                  <span className="inline-flex h-7 w-7 items-center justify-center rounded-md bg-muted text-xs font-semibold text-foreground">
                    {item.step}
                  </span>
                  <h3 className="text-base font-semibold text-foreground">
                    {item.title}
                  </h3>
                  <p className="text-sm leading-relaxed text-muted-foreground">
                    {item.detail}
                  </p>
                </CardContent>
              </Card>
            ))}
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
            <p className="font-medium text-foreground">OpenGhast (MIT License)</p>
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
              Download
            </a>
            <a
              href={OLD_BRANCH_URL}
              target="_blank"
              rel="noreferrer"
              className="hover:text-foreground"
            >
              Old Batch Version
            </a>
          </div>
        </div>
      </footer>
    </div>
  );
}

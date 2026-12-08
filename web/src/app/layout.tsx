import type { Metadata, Viewport } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import "./globals.css";

const geistSans = Geist({ variable: "--font-geist-sans", subsets: ["latin"] });
const geistMono = Geist_Mono({ variable: "--font-geist-mono", subsets: ["latin"] });

export const metadata: Metadata = {
  title: "David OS",
  description: "Private.",
  manifest: "/manifest.webmanifest",
  applicationName: "David OS",
  appleWebApp: { capable: true, title: "David OS", statusBarStyle: "default" },
  icons: { apple: "/apple-touch-icon.png", icon: "/icons/icon-192.png" },
  robots: { index: false, follow: false },
  formatDetection: { telephone: false },
};

export const viewport: Viewport = {
  themeColor: "#ffffff",
  width: "device-width",
  initialScale: 1,
  maximumScale: 1,
  viewportFit: "cover",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en-AU">
      <body className={`${geistSans.variable} ${geistMono.variable} antialiased min-h-dvh`}>
        {children}
      </body>
    </html>
  );
}

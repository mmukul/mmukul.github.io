import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "jsr:@supabase/server@^1";
import { createClient } from "jsr:@supabase/supabase-js@2";

function extractVideoId(input: string): string {
  let url: URL;
  try { url = new URL(input); } catch { throw new Error("Enter a valid YouTube URL."); }
  const host = url.hostname.toLowerCase().replace(/^www\./, "");
  let id = "";
  if (host === "youtu.be") id = url.pathname.split("/").filter(Boolean)[0] || "";
  else if (["youtube.com","m.youtube.com","music.youtube.com"].includes(host)) {
    id = url.searchParams.get("v") || "";
    if (!id) {
      const parts = url.pathname.split("/").filter(Boolean);
      if (["shorts","embed","live"].includes(parts[0] || "")) id = parts[1] || "";
    }
  } else throw new Error("Only youtube.com and youtu.be links are supported.");
  if (!/^[A-Za-z0-9_-]{11}$/.test(id)) throw new Error("The YouTube video ID is invalid.");
  return id;
}

type CaptionTrack = {baseUrl:string;languageCode?:string;name?:{simpleText?:string};kind?:string};

function parseCaptionTracks(html: string): CaptionTrack[] {
  const candidates: string[] = [];
  // YouTube may embed the player response as a JSON assignment or inside its page data.
  const playerMatch = html.match(/ytInitialPlayerResponse\s*=\s*(\{[\s\S]*?\})\s*;\s*(?:var\s+meta|<\/script>)/);
  if (playerMatch?.[1]) candidates.push(playerMatch[1]);
  const marker = '"captionTracks":';
  const at = html.indexOf(marker);
  if (at >= 0) {
    const start = html.indexOf("[", at + marker.length);
    if (start >= 0) {
      let depth = 0, inString = false, escaped = false, end = -1;
      for (let i = start; i < html.length; i++) {
        const ch = html[i];
        if (inString) {
          if (escaped) escaped = false;
          else if (ch === "\\") escaped = true;
          else if (ch === '"') inString = false;
          continue;
        }
        if (ch === '"') inString = true;
        else if (ch === "[") depth++;
        else if (ch === "]") {
          depth--;
          if (depth === 0) { end = i + 1; break; }
        }
      }
      if (end > start) {
        try {
          const tracks = JSON.parse(html.slice(start, end));
          if (Array.isArray(tracks)) return tracks.filter(t => typeof t?.baseUrl === "string");
        } catch { /* try the player-response candidates below */ }
      }
    }
  }
  for (const candidate of candidates) {
    try {
      const player = JSON.parse(candidate);
      const tracks = player?.captions?.playerCaptionsTracklistRenderer?.captionTracks;
      if (Array.isArray(tracks)) return tracks.filter((t: CaptionTrack) => typeof t?.baseUrl === "string");
    } catch { /* ignore malformed page fragments */ }
  }
  return [];
}

async function getPlayerCaptionTracks(videoId: string, html: string): Promise<CaptionTrack[]> {
  const apiKey = html.match(/"INNERTUBE_API_KEY"\s*:\s*"([^"]+)"/)?.[1];
  const clientVersion = html.match(/"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"/)?.[1] || "2.20260101.00.00";
  if (!apiKey) return [];
  const response = await fetch(`https://www.youtube.com/youtubei/v1/player?key=${encodeURIComponent(apiKey)}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "User-Agent": "Mozilla/5.0",
      "Origin": "https://www.youtube.com",
      "X-YouTube-Client-Name": "1",
      "X-YouTube-Client-Version": clientVersion,
    },
    body: JSON.stringify({
      videoId,
      context: { client: { clientName: "WEB", clientVersion, hl: "en", gl: "US" } },
      contentCheckOk: true,
      racyCheckOk: true,
    }),
  });
  if (!response.ok) return [];
  const player = await response.json();
  const tracks = player?.captions?.playerCaptionsTracklistRenderer?.captionTracks;
  return Array.isArray(tracks) ? tracks.filter((t: CaptionTrack) => typeof t?.baseUrl === "string") : [];
}

function decodeTranscript(xml: string): string {
  const doc = new DOMParser().parseFromString(xml, "application/xml");
  if (!doc || doc.querySelector("parsererror")) throw new Error("YouTube returned an unreadable captions file.");
  return Array.from(doc.querySelectorAll("text, p"))
    .map(node => (node.textContent || "").replace(/\s+/g, " ").trim())
    .filter(Boolean).join("\n");
}

export default {
  fetch: withSupabase({ auth: ["publishable", "secret"] }, async (req) => {
    if (req.method !== "POST") return Response.json({success:false,error:"Method not allowed."},{status:405});
    try {
      const supabaseUrl = Deno.env.get("SUPABASE_URL");
      const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
      const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
      const authorization = req.headers.get("Authorization");
      if (!supabaseUrl || !serviceKey || !anonKey || !authorization)
        return Response.json({success:false,error:"Server authentication configuration is incomplete."},{status:500});
      const userClient = createClient(supabaseUrl, anonKey, {auth:{autoRefreshToken:false,persistSession:false},global:{headers:{Authorization:authorization}}});
      const {data:userData,error:userError}=await userClient.auth.getUser();
      if(userError || !userData.user) return Response.json({success:false,error:"Authentication required."},{status:401});
      const adminClient=createClient(supabaseUrl,serviceKey,{auth:{autoRefreshToken:false,persistSession:false}});
      const {data:profile,error:profileError}=await adminClient.from("profiles").select("role,status").eq("id",userData.user.id).maybeSingle();
      if(profileError || profile?.role!=="admin" || profile?.status!=="active")
        return Response.json({success:false,error:"Active administrator access required."},{status:403});

      const body=await req.json();
      const videoId=extractVideoId(String(body?.video_url||"").trim());
      const controller=new AbortController();
      const timer=setTimeout(()=>controller.abort(),15000);
      let page: Response;
      try {
        page=await fetch(`https://www.youtube.com/watch?v=${videoId}`,{
          headers:{"User-Agent":"Mozilla/5.0 (compatible; NextGenTranscript/1.0)","Accept-Language":"en-US,en;q=0.9"},
          signal:controller.signal,
        });
      } finally { clearTimeout(timer); }
      if(!page.ok) throw new Error(`YouTube page request failed (${page.status}).`);
      const pageHtml=await page.text();
      let tracks=parseCaptionTracks(pageHtml);
      if(!tracks.length) tracks=await getPlayerCaptionTracks(videoId,pageHtml);
      if(!tracks.length) throw new Error("YouTube did not expose captions for this video. Check that captions are available publicly, then retry.");
      const chosen=tracks.find(t=>t.languageCode?.startsWith("en")) || tracks.find(t=>t.kind!=="asr") || tracks[0];
      if(!chosen?.baseUrl) throw new Error("YouTube did not provide a usable caption track.");
      const captionResponse=await fetch(chosen.baseUrl,{headers:{"User-Agent":"Mozilla/5.0"}});
      if(!captionResponse.ok) throw new Error(`Caption download failed (${captionResponse.status}).`);
      const transcript=decodeTranscript(await captionResponse.text());
      if(!transcript.trim()) throw new Error("The selected caption track was empty.");
      if(transcript.length>500000) throw new Error("Transcript is too large to display in the Admin Portal.");
      return Response.json({success:true,video_id:videoId,language:chosen.languageCode||"",transcript});
    } catch(error) {
      return Response.json({success:false,error:error instanceof Error?error.message:"Transcript retrieval failed."},{status:400});
    }
  })
};

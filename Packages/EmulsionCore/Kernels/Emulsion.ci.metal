#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
using namespace metal;

// ReflectionPrint.ci.metal and SlideFilm.ci.metal compile the printing kernels again from this file, with REFLECTION_PRINT
// or SLIDE_FILM defined, so a photo paper or a slide never changes the film kernels' compiled math (docs/ENGINE.md,
// "Reflection print" and "Slide film"). ViewedPrint, ViewedReflectionPrint and ViewedSlideFilm do the same with
// VIEWED_PRINT, which adds the viewing stage ("Viewing"). PRINT_STAGE_COPY leaves the other kernels out of every copy.
#ifdef VIEWED_PRINT
#define MEDIUM_KERNEL(name,medium) name##medium##Viewed
#define PRINT_STAGE_COPY
#else
#define MEDIUM_KERNEL(name,medium) name##medium
#endif
#if defined(REFLECTION_PRINT)
#define PRINT_KERNEL(name) MEDIUM_KERNEL(name,Paper)
#define PRINT_STAGE_COPY
#elif defined(SLIDE_FILM)
#define PRINT_KERNEL(name) MEDIUM_KERNEL(name,Slide)
#define PRINT_STAGE_COPY
#else
#define PRINT_KERNEL(name) MEDIUM_KERNEL(name,)
#endif

// What a slide's kernels take after d2: its 16 wavelengths, four at a time (see FilmArgs). Empty for the prints.
#ifdef SLIDE_FILM
#define SLIDE_BAND(n) float4 c##n, float4 y##n, float4 z##n, float4 r##n, float4 g##n, float4 b##n
#define SLIDE_PARAMETERS , SLIDE_BAND(0), SLIDE_BAND(1), SLIDE_BAND(2), SLIDE_BAND(3)
#define SLIDE_BAND_NAMES(n) c##n, y##n, z##n, r##n, g##n, b##n
#define SLIDE_ARGUMENTS , SLIDE_BAND_NAMES(0), SLIDE_BAND_NAMES(1), SLIDE_BAND_NAMES(2), SLIDE_BAND_NAMES(3)
#else
#define SLIDE_PARAMETERS
#define SLIDE_ARGUMENTS
#endif

// Core Image working space: extended-range linear sRGB (D65). Looks are rendered in
// linear Display P3 primaries and handed back in the working space.

// ---- Color space helpers ----
float3 toP3(float3 rgb) {
    return float3(dot(rgb,float3(.8224619687,.1775380313,0.0)),
                  dot(rgb,float3(.0331941989,.9668058011,0.0)),
                  dot(rgb,float3(.0170826307,.0723974407,.9105199286)));
}
float3 fromP3(float3 p) {
    return float3(dot(p,float3(1.2249401763,-.2249401763,0.0)),
                  dot(p,float3(-.0420569547,1.0420569547,0.0)),
                  dot(p,float3(-.0196375546,-.0786360456,1.0982736001)));
}
float lumaP3(float3 p) { return dot(p,float3(.2289746,.6917385,.0792869)); }
float lumaSRGB(float3 rgb) { return dot(rgb,float3(.2126,.7152,.0722)); }

// Björn Ottosson's OKLab (from linear sRGB).
float3 toLab(float3 rgb) {
    float3 lms = float3(dot(rgb,float3(.4122214708,.5363325363,.0514459929)),
                       dot(rgb,float3(.2119034982,.6806995451,.1073969566)),
                       dot(rgb,float3(.0883024619,.2817188376,.6299787005)));
    lms = sign(lms) * pow(abs(lms),float3(1.0/3.0));
    return float3(dot(lms,float3(.2104542553,.7936177850,-.0040720468)),
                  dot(lms,float3(1.9779984951,-2.4285922050,.4505937099)),
                  dot(lms,float3(.0259040371,.7827717662,-.8086757660)));
}
float3 fromLab(float3 lab) {
    float3 lms = float3(lab.x+.3963377774*lab.y+.2158037573*lab.z,
                       lab.x-.1055613458*lab.y-.0638541728*lab.z,
                       lab.x-.0894841775*lab.y-1.2914855480*lab.z);
    lms = lms*lms*lms;
    return float3(dot(lms,float3(4.0767416621,-3.3077115913,.2309699292)),
                  dot(lms,float3(-1.2684380046,2.6097574011,-.3413193965)),
                  dot(lms,float3(-.0041960863,-.7034186147,1.7076147010)));
}
bool insideP3(float3 rgb) { float3 p=toP3(rgb); return all(p>=-1e-5) && all(p<=1.00001); }
constant float maxChroma = .5; // the boundary search's upper end
float boundaryChroma(float L, float2 axis) {
    float lo=0, hi=maxChroma;
    for(int i=0;i<16;i++) { float t=(lo+hi)*.5; if(insideP3(fromLab(float3(L,axis*t)))) lo=t; else hi=t; }
    return lo;
}
// Power compression after the ACES Reference Gamut Compression spec (CC BY 4.0),
// applied to OKLab chroma relative to the P3 boundary at constant lightness and hue.
float compressDistance(float d, float threshold, float limit, float power) {
    if (d<threshold) return d;
    float s=(limit-threshold)/pow(pow((1.0-threshold)/(limit-threshold),-power)-1.0,1.0/power);
    float n=(d-threshold)/s;
    return threshold+s*n/pow(1.0+pow(n,power),1.0/power);
}
constant float compressionStart = .85; // fraction of the boundary chroma the fit leaves alone
constant float compressionLimit = 1.35; // fraction it maps onto the boundary
constant float compressionPower = 1.2;
constant float fullCompressionStart = .9999; // from here on no room is left to compress in, so chroma is held at the start
// Whether an OKLab color is inside compressionStart of the boundary, where the fit changes nothing: almost every pixel
// of a photo, and without the boundary search about half of the film kernel's GPU time (MOV-173, docs/ENGINE.md "Speed").
bool insideCompressionStart(float3 lab, float C) {
    return C<compressionStart*maxChroma && insideP3(fromLab(float3(lab.x,lab.yz/compressionStart)));
}
// Where the fit starts compressing the print of a photo that is `photo` (working space, inside P3) without edits: at the
// photo's own fraction of the boundary chroma if that is past compressionStart, so the photo's colors are kept (MOV-132).
float photoCompressionStart(float3 photo) {
    float3 lab=toLab(photo);
    float C=length(lab.yz);
    if (C<1e-6 || insideCompressionStart(lab,C)) return compressionStart;
    return max(compressionStart,C/max(boundaryChroma(lab.x,lab.yz/C),1e-6));
}
// An OKLab color past compressionStart, its chroma compressed from `start` on, in the working space.
float3 compressedToP3(float3 lab, float C, float start) {
    float2 axis=lab.yz/C;
    float Cb=boundaryChroma(lab.x,axis);
    float d=C/max(Cb,1e-6);
    d=start<fullCompressionStart ? min(compressDistance(d,start,compressionLimit,compressionPower),1.0) : min(d,start);
    return fromP3(clamp(toP3(fromLab(float3(lab.x,axis*d*Cb))),0.0,1.0));
}
// The output gamut fit for the relative print of a photo (both in the working space): zero edits give the photo back.
// `share` is how much of the photo's own start is kept (1 without a light leak).
float3 fitPhotoP3(float3 rgb, float3 photo, float share) {
    float3 lab=toLab(rgb);
    lab.x=clamp(lab.x,0.0,1.0);
    float C=length(lab.yz);
    if (C<1e-6) return float3(lab.x*lab.x*lab.x);
    if (insideCompressionStart(lab,C)) return fromP3(clamp(toP3(fromLab(lab)),0.0,1.0));
    return compressedToP3(lab,C,mix(compressionStart,photoCompressionStart(photo),share));
}
// The output gamut fit for a print of scene light: no photo colors to keep.
float3 fitP3(float3 rgb) { return fitPhotoP3(rgb,float3(0.0),0.0); }

// ---- Photochemical film system (see FilmModel.swift; equations must match) ----
// Kernel-argument ABI (packed by FilmModel+Kernel.swift):
// m0..m2: layer sensitivity rows. (m0.w, m1.w) = the viewing's flare and surround gamma, read by the Viewed kernels only.
// toe = (toeExposure R, G, B log10, exposure EV + rating stops). toeR = (1/toeWidth R, G, B, …).
// sh = (shoulderExposure R, G, B, …). shR = (1/shoulderWidth R, G, B, …).
// (toeR.w, sh.w, shR.w) = the printer lights without the user's (calibrated + rating) R, G, B, on every medium.
// qt0..qt2, qs0..qs2: rows of printingDensity · diag(gamma · toeWidth) and printingDensity · diag(gamma ·
// shoulderWidth); the Swift packing folds gamma and the widths in, so the kernel needs no division.
// prt = (gammaR, gammaG, gammaB, range).
// misc = (unused, Richards shape, saturation, highlight chroma retention).
// lights = printer lights (log10): calibrated + user + rating (FilmModel.ratingPrinterLights).
// d0..d2: print dye cross-absorption rows.
// The reflection-print kernels (FilmModel.paper) read the print's values differently: prt.xyz = gamma/range per dye;
// (prt.w, misc.x, misc.y) = 1/shape of the cyan, magenta and yellow curves; d0..d2 = single-pass density per full range
// of each dye, with the paper base's reflectance R, G, B in w; lights.w = the surface's reflectance.
// The slide kernels (FilmModel.slide) have no negative or print: toe.xyz and sh.xyz = the highlight and shadow bends,
// toeR and shR = 1/their widths, qt0 and qs0 = gamma · those widths, misc.zw as above, and qt1, qt2, qs1, qs2, prt and
// d0..d2 are unused. After d2 come four wavelengths at a time: −ln10 · the cyan, magenta and yellow dyes' densities, then
// the display light R, G, B through the lightest film.
// Each extern "C" kernel packs these, once, into a FilmArgs (rows as float3) for the functions below.
// Display-referred kernels add ends = soft ends (kneeHigh, a, kneeLow, b) (see SoftEnds in
// FilmModel+Display.swift); displayToScene adds i0..i2, the rows of the inverse sensitivity;
// filmSystemRelative adds ends and then baseLights = the calibrated printer lights alone; its scene sampler (the light
// as exposed) is followed by `original` (the photo's scene estimate without a leak). filmSystemRelativeLeaked, the
// relative print with a light leak, takes filmSystemRelative's arguments with `unleaked` (the light as exposed before the
// leak) after `original`; halation off is k = 0.
// Halation (filmSystem, filmSystemRelative): the scene sampler (and `original`) is followed by `glow` (halationConvolution: rgb = the glow G
// per layer R, G, B, before the exposure control). After the film arguments (for filmSystemRelative, after ends and
// baseLights) come k = returned light per layer (red, green, blue) and i0..i2 = rows of the inverse sensitivity (both
// packed by Halation.swift). filmSystemPlain and filmSystemRelativePlain (halation off) take the same arguments
// without glow, k and i0..i2. Grain is applied after the print (printGrain).
#ifdef SLIDE_FILM
struct SlideBand { float4 cyan,magenta,yellow,red,green,blue; };
#endif
struct FilmArgs {
    float3 m0,m1,m2;
    float4 toe,toeR,sh,shR;
    float3 qt0,qt1,qt2,qs0,qs1,qs2;
    float4 prt,misc;
    float3 lights,untimedLights,d0,d1,d2;
#ifdef REFLECTION_PRINT
    float3 paperBase,paperInverseShape;
    float paperSurface;
#endif
#ifdef SLIDE_FILM
    SlideBand band0,band1,band2,band3;
#endif
#ifdef VIEWED_PRINT
    float2 viewing;
#endif
};
FilmArgs filmArgs(float4 m0, float4 m1, float4 m2, float4 toe, float4 toeR, float4 sh, float4 shR,
                  float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2, float4 prt, float4 misc,
                  float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS) {
    FilmArgs f;
    f.m0=m0.xyz; f.m1=m1.xyz; f.m2=m2.xyz;
    f.toe=toe; f.toeR=toeR; f.sh=sh; f.shR=shR;
    f.qt0=qt0.xyz; f.qt1=qt1.xyz; f.qt2=qt2.xyz; f.qs0=qs0.xyz; f.qs1=qs1.xyz; f.qs2=qs2.xyz;
    f.prt=prt; f.misc=misc;
    f.lights=lights.xyz; f.untimedLights=float3(toeR.w,sh.w,shR.w); f.d0=d0.xyz; f.d1=d1.xyz; f.d2=d2.xyz;
#ifdef REFLECTION_PRINT
    f.paperBase=float3(d0.w,d1.w,d2.w); f.paperInverseShape=float3(prt.w,misc.x,misc.y); f.paperSurface=lights.w;
#endif
#ifdef SLIDE_FILM
    f.band0={SLIDE_BAND_NAMES(0)}; f.band1={SLIDE_BAND_NAMES(1)}; f.band2={SLIDE_BAND_NAMES(2)}; f.band3={SLIDE_BAND_NAMES(3)};
#endif
#ifdef VIEWED_PRINT
    f.viewing=float2(m0.w,m1.w);
#endif
    return f;
}

#ifdef VIEWED_PRINT
constant float viewedLuminanceFloor=1e-7;
// The light of a print or slide (display-linear P3, white 1) as it is looked at (FilmModel.viewed): adapted to the
// surround by luminance^(viewing.y − 1), then under the flare viewing.x.
float3 viewed(float3 light, float2 viewing) {
    return (light*pow(max(lumaP3(light),viewedLuminanceFloor),viewing.y-1.0)+viewing.x)/(1.0+viewing.x);
}
#define VIEWED(light,f) viewed(light,(f).viewing)
#else
// A macro, so the kernels without a viewing keep exactly their former expressions.
#define VIEWED(light,f) (light)
#endif

float logistic(float x) { return 1.0/(1.0+exp(-x)); }
// log(1 + e^x) without overflow (see FilmModel.softplus).
float3 softplus(float3 x) { return max(x,0.0)+log(1.0+exp(-abs(x))); }
float softplus(float x) { return max(x,0.0)+log(1.0+exp(-abs(x))); }

// Layer exposure (rgb = red, green, blue layer) of linear P3 light p, unclamped.
float3 layerExposure(float3 p, float3 m0, float3 m1, float3 m2) { return float3(dot(m0,p),dot(m1,p),dot(m2,p)); }
float3 layerExposure(float3 p, FilmArgs f) { return layerExposure(p,f.m0,f.m1,f.m2); }
// The Color control: saturation s about P3 luminance. Linear in p, so it commutes with blurring.
float3 saturated(float3 p, float s) { float Y=lumaP3(p); return Y+(p-Y)*s; }
// The lowest layer exposure (FilmModel.layerExposureFloor).
constant float layerExposureFloor=1e-7;
// log10 of layer exposure E relative to mid-gray, E clamped to layerExposureFloor.
float3 logExposure(float3 E) { return log10(max(E,float3(layerExposureFloor))/0.18); }
float logExposure(float E) { return log10(max(E,layerExposureFloor)/0.18); }
// Layer exposure with its halation: E′ = (E + k·glow)/(1 + k) (Halation.exposureWithHalation).
float3 exposureWithHalation(float3 E, float3 glow, float3 k) { return (E+k*glow)/(1.0+k); }
float exposureWithHalation(float E, float glow, float k) { return (E+k*glow)/(1.0+k); }

// What the layers receive from scene light p (linear P3): logE, their log exposure with halation,
// and q, the light they see (after the exposure control and saturation) with the halation's change
// of layer exposure carried back through the inverse sensitivity i0..i2 (q feeds highlight chroma
// retention). The glow G was computed without the exposure control (halationSource), so it is
// scaled by 2^EV here; negative lobes are clamped. With k = 0 the glow drops out exactly.
struct LayerExposure { float3 q; float3 logE; };
// Scene light p after the exposure control (toe.w) and the Color control's saturation (misc.z).
float3 exposedLight(float3 p, FilmArgs f) { return saturated(p*exp2(f.toe.w),f.misc.z); }
// The light chroma retention reads for scene light p, which q = exposedLight(p) exposes: a channel the photo has below
// zero (outside P3) counts as no light, one the Color control drives there stays (FilmModel.retentionLight).
float3 retentionLight(float3 q, float3 p, FilmArgs f) { return max(q,min(exposedLight(max(p,0.0),f),0.0)); }
LayerExposure exposeLayers(float3 p, float3 glow, float3 k, float3 i0, float3 i1, float3 i2, FilmArgs f) {
    float3 q=exposedLight(p,f);
    float3 E=max(layerExposure(q,f),0.0);
    float3 halated=exposureWithHalation(E,max(glow,0.0)*exp2(f.toe.w),k);
    // Only the light halation adds is carried to q: where it lowers a layer's exposure (the core of
    // a small source), chroma retention would otherwise tint a clipped highlight.
    float3 dE=max(halated-E,0.0);
    return {retentionLight(q,p,f)+float3(dot(i0,dE),dot(i1,dE),dot(i2,dE)),logExposure(halated)};
}

#ifdef SLIDE_FILM
// ---- Slide film (see FilmModel+Slide.swift) ----
// The light of four wavelengths through dye amounts `dye`.
float3 bandLight(float3 dye, SlideBand b) {
    float4 t=exp(b.cyan*dye.x+b.magenta*dye.y+b.yellow*dye.z);
    return float3(dot(b.red,t),dot(b.green,t),dot(b.blue,t));
}
// Layer log exposure → displayed slide (display-linear P3; FilmModel.Slide.viewed). Each light in f.lights takes the
// same log exposure away, so more light darkens, as in a print.
float3 filmRender(float3 logE, FilmArgs f) {
    float3 x=logE-f.lights;
    float3 dye=f.qt0*softplus((f.toe.xyz-x)*f.toeR.xyz)-f.qs0*softplus((f.sh.xyz-x)*f.shR.xyz);
    return bandLight(dye,f.band0)+bandLight(dye,f.band1)+bandLight(dye,f.band2)+bandLight(dye,f.band3);
}
#else
// Layer log exposure → printing density above minimum density (FilmModel.negativePrintingDensity).
float3 negativeDensity(float3 logE, FilmArgs f) {
    // FilmModel.negativeDyeAmount through printingDensity, with gamma and the widths folded into qt and qs.
    float3 spt=softplus((logE-f.toe.xyz)*f.toeR.xyz), sps=softplus((logE-f.sh.xyz)*f.shR.xyz);
    return float3(dot(f.qt0,spt),dot(f.qt1,spt),dot(f.qt2,spt))-float3(dot(f.qs0,sps),dot(f.qs1,sps),dot(f.qs2,sps));
}

#ifdef REFLECTION_PRINT
// ---- Reflection print (see PaperOptics.swift; the constants and the table must match) ----
constant float paperPathExponent=2.12765521;
constant float paperDirectTransmission=0.386197717;
constant int paperTableSteps=64;
constant float paperInternalReflectance[65]={
    0, 2.17638395e-05, 0.000128352386, 0.000371081975, 0.000795592349, 0.0014441635, 0.00235641149, 0.00356958754,
    0.00511872091, 0.00703668661, 0.00935423245, 0.0120999822, 0.015300424, 0.0189798889, 0.0231605229, 0.0278622554,
    0.033102763, 0.0388974327, 0.0452593224, 0.052199121, 0.0597251073, 0.067843109, 0.0765564607, 0.0858659626,
    0.0957698391, 0.106263697, 0.117340486, 0.128990456, 0.141201122, 0.153957221, 0.167240679, 0.181030571,
    0.195303093, 0.210031524, 0.225186201, 0.24073449, 0.256640763, 0.272866382, 0.289369679, 0.306105951,
    0.323027454, 0.340083411, 0.35722002, 0.374380479, 0.39150502, 0.408530955, 0.425392742, 0.442022064,
    0.458347932, 0.474296816, 0.489792804, 0.504757793, 0.519111732, 0.532772907, 0.545658295, 0.557683988,
    0.568765715, 0.578819478, 0.587762334, 0.595513374, 0.601994946, 0.607134246, 0.610865416, 0.613132488,
    0.613893965
};
// 1 − e^(−x) for x ≥ 0, by its series where the subtraction would lose float precision.
float oneMinusExp(float x) { return x<0.02 ? x*(1.0-x*(0.5-x/6.0)) : 1.0-exp(-x); }
// Single-pass dye density → reflectance (PaperOptics.reflectance).
float paperReflectance(float density, float base, float surface) {
    float depth=M_LN10_F*max(density,0.0);
    float position=(1.0-sqrt(oneMinusExp(depth)))*float(paperTableSteps);
    int i=min(int(position),paperTableSteps-1);
    float internal=mix(paperInternalReflectance[i],paperInternalReflectance[i+1],position-float(i));
    return surface+paperDirectTransmission*base*exp(-paperPathExponent*depth)/(1.0-base*internal);
}
// Printing density → displayed reflection print (display-linear P3; FilmModel.Paper.printed).
float3 printedLight(float3 dNeg, FilmArgs f) {
    float3 kp=4.0*f.prt.xyz*(f.lights-dNeg);
    float3 dye=pow(float3(logistic(kp.x),logistic(kp.y),logistic(kp.z)),f.paperInverseShape);
    // paperReflectance at no dye: the table's last entry.
    float3 white=f.paperSurface+paperDirectTransmission*f.paperBase/(1.0-f.paperBase*paperInternalReflectance[paperTableSteps]);
    return float3(paperReflectance(dot(f.d0,dye),f.paperBase.x,f.paperSurface),
                  paperReflectance(dot(f.d1,dye),f.paperBase.y,f.paperSurface),
                  paperReflectance(dot(f.d2,dye),f.paperBase.z,f.paperSurface))/white;
}
#else
// Printing density → displayed print (display-linear P3; FilmModel.printed).
float3 printedLight(float3 dNeg, FilmArgs f) {
    float3 logP=f.lights-dNeg;
    float3 kp=4.0*f.prt.xyz/f.prt.w;
    float3 dP=f.prt.w*pow(float3(logistic(kp.x*logP.x),logistic(kp.y*logP.y),logistic(kp.z*logP.z)),float3(1.0/f.misc.y));
    return exp10(-float3(dot(f.d0,dP),dot(f.d1,dP),dot(f.d2,dP)));
}
#endif
// Layer log exposure → displayed print (display-linear P3).
float3 filmRender(float3 logE, FilmArgs f) { return printedLight(negativeDensity(logE,f),f); }
#endif // SLIDE_FILM

// Highlight chroma retention rises over retentionOnsetStops; over retentionWhiteStops its target turns to the neutral
// print's white and its weight to 1 (brightest channel's stops over mid-gray; FilmModel.retentionWeight); artistic.
constant float2 retentionOnsetStops=float2(1.5,4.0);
constant float2 retentionWhiteStops=float2(6.0,9.0);

// How saturated light may be before retention's neutral starts to lose the user's timing, and where it has none left.
constant float2 retentionTimingSaturation=float2(0.25,0.75);
// Retention's neutral for light q, brightest channel m: gray, colored for near-neutral light by the ratio the user's
// printer lights change the film's own print of m by (FilmModel.timedNeutral).
float3 timedNeutral(float3 q, float m, FilmArgs f) {
    float3 logE=logExposure(layerExposure(float3(m),f));
    float3 timed=filmRender(logE,f);
    float saturation=(m-min(q.x,min(q.y,q.z)))/m;
    float share=1.0-smoothstep(retentionTimingSaturation.x,retentionTimingSaturation.y,saturation);
    if(share<=0.0 || all(f.lights==f.untimedLights)) { return float3(timed.y); }
    f.lights=f.untimedLights;
    float3 untimed=filmRender(logE,f);
    return mix(float3(timed.y),timed*untimed.y/untimed,share);
}
// The print o (display-linear P3) of light q with highlight chroma retention (misc.w), which blends bright
// saturated light toward a ratio-preserving rendering through the same neutral response (see FilmModel.retained).
float3 retained(float3 o, float3 q, FilmArgs f) {
    float m=max(max(q.x,q.y),max(q.z,layerExposureFloor));
    float stops=log2(m/0.18);
    float white=smoothstep(retentionWhiteStops.x,retentionWhiteStops.y,stops);
    float onset=f.misc.w*smoothstep(retentionOnsetStops.x,retentionOnsetStops.y,stops);
    float w=onset+(1.0-onset)*white;
    if(w>0.0) {
        float3 neutral=timedNeutral(q,m,f);
        float3 ratio=q/m*neutral;
        o=mix(o,ratio+(neutral-ratio)*white,w);
    }
    return o;
}
// q (the light the layers see) and logE (their log exposure, see exposeLayers) → displayed print
// (display-linear P3) before the gamut fit: filmRender plus highlight chroma retention, as it is looked at.
float3 filmPrint(float3 q, float3 logE, FilmArgs f) { return VIEWED(retained(filmRender(logE,f),q,f),f); }

// Scene light (working space, premultiplied) and the halation glow → displayed print (working space), soft-mapped
// into P3.
extern "C" float4 PRINT_KERNEL(filmSystem)(coreimage::sample_t sample, coreimage::sample_t glow,
                             float4 m0, float4 m1, float4 m2,
                             float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                             float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS,
                             float4 k, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 p=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2 SLIDE_ARGUMENTS);
    LayerExposure x=exposeLayers(p,glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 o=filmPrint(x.q,x.logE,f);
    return float4(fitP3(fromP3(o))*a,a);
}
// filmSystem with halation off: no glow sampler, k or i0..i2, so a look-only render doesn't pay for them.
// Matches filmSystem at k = 0 up to float rounding (HalationTests.halationZeroIsTheCleanRender).
extern "C" float4 PRINT_KERNEL(filmSystemPlain)(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2,
                                  float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                  float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS) {
    float a=sample.a;
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2 SLIDE_ARGUMENTS);
    float3 p=toP3(sample.rgb/max(a,1e-6));
    float3 q=exposedLight(p,f);
    float3 logE=logExposure(max(layerExposure(q,f),0.0));
    float3 o=filmPrint(retentionLight(q,p,f),logE,f);
    return float4(fitP3(fromP3(o))*a,a);
}

// ---- Negative and print apart (see FilmModel+NegativeExport.swift; equations must match) ----
// encoding = (signal of minimum density, signal per unit density), signal = 10-bit code / 1023 (CineonLog.swift).

// The highest log10 exposure relative to mid-gray the engine reaches (FilmModel.maximumLogExposure).
constant float maximumLogExposure=6.0;
constant int densitySearchSteps=24;

#ifndef PRINT_STAGE_COPY
// Scene light (working space, premultiplied) and the halation glow → the negative's printing density as Cineon
// signal per channel, opaque. Arguments as filmSystem, plus encoding. Light too bright for the top code is
// brought down, all layers alike, until it fits (FilmModel.exposure(_:within:)); export only (a bisection per pixel).
extern "C" float4 negativeToCineon(coreimage::sample_t sample, coreimage::sample_t glow,
                                   float4 m0, float4 m1, float4 m2,
                                   float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                   float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2,
                                   float4 k, float4 i0, float4 i1, float4 i2, float4 encoding) {
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
    LayerExposure x=exposeLayers(toP3(sample.rgb/max(sample.a,1e-6)),glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 density=negativeDensity(x.logE,f);
    float limit=(1.0-encoding.x)/encoding.y;
    if(any(density>limit)) {
        float lo=0.0, hi=maximumLogExposure;
        for(int i=0;i<densitySearchSteps;i++) {
            float mid=(lo+hi)*.5;
            if(any(negativeDensity(x.logE-mid,f)>limit)) { lo=mid; } else { hi=mid; }
        }
        density=negativeDensity(x.logE-hi,f);
    }
    return float4(clamp(encoding.x+density*encoding.y,0.0,1.0),1.0);
}
#endif

#ifndef SLIDE_FILM
// Cineon signal of a negative → its displayed print (working space), soft-mapped into P3, opaque. The film arguments,
// then i0..i2 = rows of the inverse sensitivity, p0..p2 = rows of the inverse printing-density matrix, and encoding.
// Chroma retention needs the light the layers saw: bisection finds each layer's exposure from its dye amount. Export
// only (the bisection is per pixel).
extern "C" float4 PRINT_KERNEL(cineonToPrint)(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2,
                                float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2,
                                float4 i0, float4 i1, float4 i2, float4 p0, float4 p1, float4 p2,
                                float4 encoding) {
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
    float3 density=(sample.rgb-encoding.x)/encoding.y;
    float3 dye=float3(dot(p0.xyz,density),dot(p1.xyz,density),dot(p2.xyz,density));
    float3 lo=float3(log10(layerExposureFloor/0.18)), hi=float3(maximumLogExposure);
    for(int i=0;i<densitySearchSteps;i++) {
        float3 mid=(lo+hi)*.5;
        float3 d=negativeDensity(mid,f), amount=float3(dot(p0.xyz,d),dot(p1.xyz,d),dot(p2.xyz,d));
        lo=select(lo,mid,amount<dye); hi=select(mid,hi,amount<dye);
    }
    float3 E=0.18*exp10((lo+hi)*.5);
    float3 q=float3(dot(i0.xyz,E),dot(i1.xyz,E),dot(i2.xyz,E));
    return float4(fitP3(fromP3(VIEWED(retained(printedLight(density,f),q,f),f))),1.0);
}
#endif

// ---- Display-referred sources (see FilmModel+Display.swift; equations must match) ----
// Display white and black are given a finite scene estimate (FilmLook constants, mirrored here
// for the bisection bracket): engineering choices, not measurements.
constant float displayCeilingStops=4.0;
constant float displayFloorStops=-6.0;  // where the fitted toe still gives the print a slope (banding sweep)
constant float displaySearchMarginStops=0.5;
constant int displaySearchSteps=22;

// F_n: display-linear green of the calibrated print of a neutral scene `linear`, at zero edits, before its viewing
// (filmRender takes log exposure, so f's exposure and saturation don't enter; f.lights are the
// printer lights used).
float neutralPrint(float linear, FilmArgs f) {
    return filmRender(logExposure(layerExposure(float3(linear),f)),f).y;
}
// F_n of each component: three neutral scenes, one per channel.
float3 neutralPrint3(float3 v, FilmArgs f) {
    return float3(neutralPrint(v.x,f),neutralPrint(v.y,f),neutralPrint(v.z,f));
}
// Soft ends K: identity between the knees, compressing display values toward the print's
// reachable range [F_n(floor), F_n(ceiling)]; `expand` is the closed-form inverse on that range.
float compressEnds(float y, float4 ends) {
    if(y>ends.x) { float u=y-ends.x; return ends.x+u/(1.0+ends.y*u); }
    if(y<ends.z) { float u=ends.z-y; return ends.z-u/(1.0+ends.w*u); }
    return y;
}
float expandEnds(float v, float4 ends) {
    if(v>ends.x) { float u=v-ends.x; return ends.x+u/(1.0-ends.y*u); }
    if(v<ends.z) { float u=ends.z-v; return ends.z-u/(1.0-ends.w*u); }
    return v;
}
float3 compressEnds3(float3 y, float4 ends) { return float3(compressEnds(y.x,ends),compressEnds(y.y,ends),compressEnds(y.z,ends)); }
float3 expandEnds3(float3 v, float4 ends) { return float3(expandEnds(v.x,ends),expandEnds(v.y,ends),expandEnds(v.z,ends)); }

#ifndef VIEWED_PRINT
// Display-referred photo (display-linear, working space, premultiplied) → scene estimate (linear,
// working space, premultiplied). Per channel, bisection finds the neutral exposure v whose print
// equals the soft-ended display value; the layers are then given exactly v (s = sensitivity⁻¹·v).
extern "C" float4 PRINT_KERNEL(displayToScene)(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2,
                                 float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                 float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS,
                                 float4 ends, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 x=clamp(toP3(sample.rgb/max(a,1e-6)),0.0,1.0);
    float3 target=compressEnds3(x,ends);
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2 SLIDE_ARGUMENTS);
    float3 lo=float3(displayFloorStops-displaySearchMarginStops), hi=float3(displayCeilingStops+displaySearchMarginStops);
    for(int i=0;i<displaySearchSteps;i++) {
        float3 mid=(lo+hi)*.5;
        float3 o=neutralPrint3(0.18*exp2(mid),f);
        lo=select(lo,mid,o<target); hi=select(mid,hi,o<target);
    }
    float3 v=0.18*exp2((lo+hi)*.5);
    float3 s=float3(dot(i0.xyz,v),dot(i1.xyz,v),dot(i2.xyz,v));
    return float4(fromP3(s)*a,a);
}
#endif

#ifdef SLIDE_FILM
constant float slideComparisonShare=0.05;
// A slide as printedRelative compares it (FilmModel.comparable).
float3 comparable(float3 picture) {
    return max(picture,slideComparisonShare*max(picture.x,max(picture.y,picture.z)));
}
#endif
// Retention's neutral stays gray on a display-referred photo even with Warmth and Tint: its picture has no room above
// white, so a colored one leaves the gamut (docs/ENGINE.md, "Print timing").
FilmArgs grayRetention(FilmArgs f) { f.untimedLights=f.lights; return f; }
struct RelativePrint { float3 print,photo; }; // display-linear P3: the edited photo, and the photo without edits
// The edited print e (display-linear P3) of scene estimate s0 applied to the photo: the edited
// print's change from the zero-edit print (calibrated printer lights baseLights) carried onto the
// original display value (see FilmModel.relative). The ratio g carries the photo's offset from its
// print. Where g < 1 a lift lets a zero channel rise (desaturation): (1−g)²·d when brightening,
// (1−g)²·t·d·e/b when darkening, t = min(1, g/(1−g)²), so the slope through zero edits is
// continuous for g ≥ 0.382 and the result never falls below zero.
RelativePrint printedRelative(float3 e, float3 s0, FilmArgs f, float4 ends, float3 baseLights) {
    // The zero-edit print: the calibrated printer lights alone (filmPrint takes the light already
    // exposed and saturated, so f's exposure and saturation don't enter).
    FilmArgs base=f; base.lights=base.untimedLights=baseLights;
    float3 E=max(layerExposure(s0,f),float3(layerExposureFloor));
#ifdef SLIDE_FILM
    e=comparable(e);
    float3 bb=max(comparable(filmPrint(max(s0,0.0),logExposure(E),base)),float3(1e-6));
#else
    float3 bb=max(filmPrint(max(s0,0.0),logExposure(E),base),float3(1e-6));
#endif
    // Clamped to what the soft ends produce for display 0…1, so the inverse stays in 0…1 (the outer
    // clamp only removes rounding at the ends).
    float lo=compressEnds(0.0,ends), hi=compressEnds(1.0,ends);
    float3 photo=clamp(expandEnds3(clamp(neutralPrint3(E,base),lo,hi),ends),0.0,1.0);
    float3 g=photo/bb;
    float3 shortfall=(1.0-g)*(1.0-g);
    float3 d=e-bb;
    float3 t=select(float3(1.0),g/max(shortfall,float3(1e-12)),shortfall>g);
    float3 lift=select(shortfall*t*d*e/bb,shortfall*d,d>=0.0);
    return RelativePrint{e*g+select(float3(0.0),lift,g<1.0),photo};
}
// printedRelative fitted into P3, in the working space.
float3 fittedRelative(float3 e, float3 s0, FilmArgs f, float4 ends, float3 baseLights) {
    RelativePrint r=printedRelative(e,s0,f,ends,baseLights);
    return fitPhotoP3(fromP3(r.print),fromP3(r.photo),1.0);
}

// Scene estimate of a display-referred photo as exposed (linear working space, premultiplied: with a light leak, if
// any), the estimate itself (`original`, without it) and the halation glow → displayed print (working space),
// soft-mapped into P3. The edited print of the exposed light, change from the zero-edit print of the original, is
// applied to the original display value, so zero edits reproduce the photo and a leak gets the film's
// response; edit arguments as filmSystem, plus ends and the calibrated printer lights (baseLights). Halation enters the edited print only.
extern "C" float4 PRINT_KERNEL(filmSystemRelative)(coreimage::sample_t sample, coreimage::sample_t original, coreimage::sample_t glow,
                                     float4 m0, float4 m1, float4 m2,
                                     float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                     float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS,
                                     float4 ends, float4 baseLights, float4 k, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 s0=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=grayRetention(filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2 SLIDE_ARGUMENTS));
    LayerExposure x=exposeLayers(s0,glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 e=filmPrint(x.q,x.logE,f);
    return float4(fittedRelative(e,toP3(original.rgb/max(original.a,1e-6)),f,ends,baseLights.xyz)*a,a);
}
// filmSystemRelative with halation off (as filmSystemPlain).
extern "C" float4 PRINT_KERNEL(filmSystemRelativePlain)(coreimage::sample_t sample, coreimage::sample_t original, float4 m0, float4 m1, float4 m2,
                                          float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                          float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS,
                                          float4 ends, float4 baseLights) {
    float a=sample.a;
    float3 s0=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=grayRetention(filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2 SLIDE_ARGUMENTS));
    float3 q=exposedLight(s0,f);
    float3 logE=logExposure(max(layerExposure(q,f),0.0));
    float3 e=filmPrint(retentionLight(q,s0,f),logE,f);
    return float4(fittedRelative(e,toP3(original.rgb/max(original.a,1e-6)),f,ends,baseLights.xyz)*a,a);
}

// Share of the photo's own offset from its print that stays under a light leak, per channel: the part of the layer's
// exposure that is the photo's, less the white retention turns the print to under the leak (FilmModel.photoShare).
// x and x0: what the layers receive with the leak and without, both with the halation. Both exposures are weighed over
// photoShareFloor plus photoShareCrosstalk of the photo's brightest layer: a leak too faint to show in the print, or in
// one layer under a bright one, must not take a dark channel's offset away at once.
constant float photoShareFloor=0.18/32.0;
constant float photoShareCrosstalk=0.25;
float retentionWhiteShare(float3 q) {
    return smoothstep(retentionWhiteStops.x,retentionWhiteStops.y,log2(max(max(q.x,q.y),max(q.z,layerExposureFloor))/0.18));
}
float3 photoShare(LayerExposure x, LayerExposure x0) {
    float3 E=0.18*exp10(x.logE), E0=0.18*exp10(x0.logE);
    float base=photoShareFloor+photoShareCrosstalk*max(max(E0.x,E0.y),E0.z);
    return min((E0+base)/(E+base),1.0)*(1.0-max(retentionWhiteShare(x.q)-retentionWhiteShare(x0.q),0.0));
}
// filmSystemRelative for a photo with a light leak: where the leak's light takes over from the photo's, the print turns
// from the photo's relative print to the film's own print of the light, as on scene light (photoShare). `unleaked` is the
// light as exposed before the leak. Halation off is k = 0. A kernel of its own, so renders without a leak are unchanged.
extern "C" float4 PRINT_KERNEL(filmSystemRelativeLeaked)(coreimage::sample_t sample, coreimage::sample_t original, coreimage::sample_t unleaked,
                                           coreimage::sample_t glow, float4 m0, float4 m1, float4 m2,
                                           float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                           float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2 SLIDE_PARAMETERS,
                                           float4 ends, float4 baseLights, float4 k, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 s0=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2 SLIDE_ARGUMENTS);
    FilmArgs photo=grayRetention(f);
    LayerExposure x=exposeLayers(s0,glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 o=filmRender(x.logE,f);
    RelativePrint relative=printedRelative(VIEWED(retained(o,x.q,photo),f),toP3(original.rgb/max(original.a,1e-6)),photo,ends,baseLights.xyz);
    LayerExposure x0=exposeLayers(toP3(unleaked.rgb/max(unleaked.a,1e-6)),glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 share=photoShare(x,x0);
    float3 print=mix(VIEWED(retained(o,x.q,f),f),relative.print,share);
    return float4(fitPhotoP3(fromP3(print),fromP3(relative.photo),min(share.x,min(share.y,share.z)))*a,a);
}

#if !defined(REFLECTION_PRINT) && !defined(SLIDE_FILM)
// ---- Black-and-white film (FilmModel+Monochrome.swift; equations must match) ----
// weights = (exposure per unit of linear P3 red, green, blue; 2^(exposure EV + rating stops)).
// curve = (toeExposure, 1/toeWidth, shoulderExposure, 1/shoulderWidth), log10 relative to mid-gray.
// slopes = (gamma · toeWidth, gamma · shoulderWidth, printer light (calibrated + rating), 4 · paper gamma / paper range).
// paper = (paper density range, 1/Richards shape), then in the Viewed kernels the viewing's flare and surround gamma.
#ifdef VIEWED_PRINT
typedef float4 MonochromePaper;
#else
typedef float2 MonochromePaper;
#endif
// The layer's exposure E → display-linear light off the print, paper white at 1.
float monochromePrint(float E, float4 curve, float4 slopes, MonochromePaper paper) {
    float logE=logExposure(E);
    float density=slopes.x*softplus((logE-curve.x)*curve.y)-slopes.y*softplus((logE-curve.z)*curve.w);
    float light=exp10(-paper.x*pow(logistic(slopes.w*(slopes.z-density)),paper.y));
#ifdef VIEWED_PRINT
    return viewed(float3(light),paper.zw).x;
#else
    return light;
#endif
}
// Scene light (working space, premultiplied) and the halation glow (halationConvolution, the one layer in every channel,
// before the exposure control) → displayed print (working space), R = G = B. k = returned light per unit of exposure.
extern "C" float4 PRINT_KERNEL(monochromeSystem)(coreimage::sample_t sample, coreimage::sample_t glow, float4 weights, float4 curve,
                                   float4 slopes, MonochromePaper paper, float k) {
    float a=sample.a;
    float E=max(dot(weights.xyz,toP3(sample.rgb/max(a,1e-6))),0.0);
    E=exposureWithHalation(E,max(glow.r,0.0),k)*weights.w;
    return float4(float3(monochromePrint(E,curve,slopes,paper))*a,a);
}
// monochromeSystem with halation off.
extern "C" float4 PRINT_KERNEL(monochromeSystemPlain)(coreimage::sample_t sample, float4 weights, float4 curve, float4 slopes, MonochromePaper paper) {
    float a=sample.a;
    float E=dot(weights.xyz,toP3(sample.rgb/max(a,1e-6)))*weights.w;
    return float4(float3(monochromePrint(E,curve,slopes,paper))*a,a);
}
#endif

#ifndef PRINT_STAGE_COPY
// ---- Input transforms: camera log / display encodings → working-space light ----
// Code values arrive untouched (the source image is created without color matching). Each curve
// below takes its formula's own input: 10-bit legal code / 1023 for S-Log3, LogC3 and V-Log, the
// BT.2100 signal E′ for the rest (see InputColorSpace.formulaTakesCodeValues).
// Constants: manufacturers' white papers (see ColorSpaces.swift, which mirrors this).
// Largest half float. Caps decoded light, which a color brighter than its alpha allows would take to infinity.
constant float halfFloatMax=65504.0;
float decodeCurve(float v, int curve) {
    switch (curve) {
    case 1: { // Apple Log
        float r0=-0.05641088, sigma=47.28711236, beta=0.00964052, gamma=0.08550479, delta=0.69336945;
        float pt=sigma*(0.01-r0)*(0.01-r0);
        if (v>=pt) return exp2((v-delta)/gamma)-beta;
        return v>=0.0 ? sqrt(v/sigma)+r0 : r0; }
    case 2: // Sony S-Log3
        return v>=171.2102946929/1023.0 ? exp10((1023.0*v-420.0)/261.5)*0.19-0.01
                                         : (1023.0*v-95.0)*0.01125/(171.2102946929-95.0);
    case 3: // ARRI LogC3 EI 800
        return v>0.149658 ? (exp10((v-0.385537)/0.247190)-0.052272)/5.555556 : (v-0.092809)/5.367655;
    case 4: { // ARRI LogC4
        float a=(262144.0-16.0)/117.45, b=(1023.0-95.0)/1023.0, c=95.0/1023.0;
        float s=(7.0*log(2.0)*exp2(7.0-14.0*c/b))/(a*b), t=(exp2(14.0*(-c/b)+6.0)-64.0)/a;
        return v>=0.0 ? (exp2(14.0*((v-c)/b)+6.0)-64.0)/a : v*s+t; }
    case 5: // Panasonic V-Log
        return v<0.181 ? (v-0.125)/5.6 : exp10((v-0.598206)/0.241514)-0.00873;
    case 6: // DaVinci Intermediate
        return v>0.02740668 ? exp2(v/0.07329248-7.0)-0.0075 : v/10.44426855;
    case 7: // ACEScct
        return v<=0.155251141552511 ? (v-0.0729055341958355)/10.5402377416545 : min(exp2(v*17.52-9.72),halfFloatMax);
    case 8: { // BT.2100 HLG inverse OETF, scaled so 38% signal = 18% gray (BT.2408);
              // sub-black signals mirror (odd extension) so the curve stays monotonic
        float a=0.17883277, b=0.28466892, c=0.55991073, sceneScale=0.18/(0.38*0.38/3.0);
        float e=v<=0.5 ? v*abs(v)/3.0 : (exp((v-c)/a)+b)/12.0;
        return e*sceneScale; }
    case 9: return sign(v)*pow(abs(v),2.4); // odd extension below 0 (sub-black policy, ENGINE.md)
    case 10: return v<=0.04045 ? v/12.92 : pow((v+0.055)/1.055,2.4);
    default: return v;
    }
}
// Samples → working-space scene light. Each row maps (sample 1, 2, 3, 1) to one channel's curve
// input; Swift folds the signal range, the Y′CbCr matrix and the curve's code-value re-coding
// into these rows once per clip (see CurveInputTransform in VideoSignal.swift).
float3 samplesToWorking(float4 p, float4 r0, float4 r1, float4 r2, float curve, float4 m0, float4 m1, float4 m2) {
    int c=int(curve+0.5);
    float3 v=float3(decodeCurve(dot(r0,p),c),decodeCurve(dot(r1,p),c),decodeCurve(dot(r2,p),c));
    v=clamp(v,-halfFloatMax,halfFloatMax);
    return clamp(float3(dot(m0.xyz,v),dot(m1.xyz,v),dot(m2.xyz,v)),-halfFloatMax,halfFloatMax);
}
// R′G′B′ code values (no color matching, premultiplied) → working-space scene light, premultiplied. No alpha is
// no light.
extern "C" float4 inputTransform(coreimage::sample_t s, float4 r0, float4 r1, float4 r2, float curve,
                                 float4 m0, float4 m1, float4 m2) {
    float a=s.a;
    if(a<1e-6) { return float4(0.0); }
    return float4(samplesToWorking(float4(s.rgb/a,1.0),r0,r1,r2,curve,m0,m1,m2)*a,a);
}
// Y′ and CbCr planes (chroma already upsampled onto the luma grid) → working-space scene light, opaque.
extern "C" float4 ycbcrInputTransform(coreimage::sample_t luma, coreimage::sample_t chroma, float4 r0, float4 r1, float4 r2,
                                      float curve, float4 m0, float4 m1, float4 m2) {
    return float4(samplesToWorking(float4(luma.r,chroma.r,chroma.g,1.0),r0,r1,r2,curve,m0,m1,m2),1.0);
}

// ---- Halation (see Halation.swift; equations must match) ----
// Light re-exposing the emulsion from behind after reflecting at the back of the base; linear in
// exposure. The film kernels add the glow to the layer exposure (exposeLayers).

// Clipped-highlight estimate (Halation+HighlightEnergy.swift); artistic, see docs/ENGINE.md "Night film".
constant float2 highlightEnergySurround=float2(0.08,0.3);
// Largest boosted layer exposure: 2^15, half of half float's largest value, keeps the glow finite.
constant float halationMaxSourceExposure=32768.0;
// Scene light → clipped light c = rgb·smoothstep(start, full, brightest channel), and in alpha (not an opacity) its
// soft-clip share k·Σmax(c, 0). k = 2^(−soft.x·(1 − h)), the hardness h = smoothstep(soft.y, soft.z, min(c)/max(c)): 1
// when every channel clips. Linear in light, so a resampled light keeps each pixel's k, weighted by its light, where
// mixing the colours first would not (a white core beside a coloured fringe).
extern "C" float4 highlightClippedLight(coreimage::sample_t sample, float4 energy, float4 soft) {
    float3 rgb=sample.rgb/max(sample.a,1e-6);
    float3 c=rgb*smoothstep(energy.y,energy.z,max(rgb.x,max(rgb.y,rgb.z)));
    float3 positive=max(c,0.0);
    float hard=smoothstep(soft.y,soft.z,min(positive.x,min(positive.y,positive.z))/max(max(positive.x,max(positive.y,positive.z)),1e-6));
    return float4(c,exp2(-soft.x*(1.0-hard))*(positive.x+positive.y+positive.z));
}
// Clipped light c (highlightClippedLight, maybe resampled) and the scene → r = the clipped share w = min(max(brightest
// channel of c / full, 0), 1), g = the unclipped brightness min(brightest scene channel / full, 1)·(1 − w); opaque.
// Blurred into the surround: how much of it is clipped (a lamp's little, a clipped sky's much) and how lit the rest is.
extern "C" float4 highlightSurroundSource(coreimage::sample_t light, coreimage::sample_t scene, float4 energy) {
    float3 c=light.rgb, p=scene.rgb/max(scene.a,1e-6);
    float w=clamp(max(c.x,max(c.y,c.z))/energy.z,0.0,1.0);
    float u=clamp(max(p.x,max(p.y,p.z))/energy.z,0.0,1.0)*(1.0-w);
    return float4(w,u,0.0,1.0);
}
// Scene light (working space, premultiplied) → layer exposure E = max(sensitivity·saturated(p), 0)
// (rgb = red, green, blue layer), opaque: the film kernels' layer exposure without the exposure
// control. The renderer convolves it with the profile (halationConvolution).
float3 halationExposure(float3 p, float4 m0, float4 m1, float4 m2, float saturation) {
    return max(layerExposure(saturated(p,saturation),m0.xyz,m1.xyz,m2.xyz),0.0);
}
extern "C" float4 halationSource(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2, float saturation) {
    return float4(min(halationExposure(toP3(sample.rgb/max(sample.a,1e-6)),m0,m1,m2,saturation),halationMaxSourceExposure),1.0);
}
// halationSource boosted by p + gain·max(c, 0) (Halation.highlightEnergySource), capped (Halation.cappedSourceExposure). energy = (lamp stops, start,
// full, extended stops); lit = (0, the surround brightness range over which the boost goes). The soft-clip share k =
// clippedLight.a / Σc (highlightClippedLight) takes log2 k off the stops, never below 0, so a soft clip is never
// darkened: 2^stops = max(2^energy.x·k, 1). The gain is a lamp's, 2^stops − 1, moving to an extended area's,
// 2^min(energy.w, stops) − 1, as the surround's clipped share (surround.r) rises over highlightEnergySurround, and fades
// to none as the surround's unclipped brightness (surround.g) rises over lit.yz: a clipped patch inside a bright area is
// not a lamp.
extern "C" float4 halationSourceClipped(coreimage::sample_t sample, coreimage::sample_t clippedLight, coreimage::sample_t surround,
                                        float4 m0, float4 m1, float4 m2, float saturation, float4 energy, float4 lit) {
    float3 c=max(clippedLight.rgb,0.0);
    float k=clamp(clippedLight.a/max(c.x+c.y+c.z,1e-6),0.0,1.0);
    float scale=max(exp2(energy.x)*k,1.0);
    float gain=mix(scale-1.0,min(exp2(energy.w),scale)-1.0,smoothstep(highlightEnergySurround.x,highlightEnergySurround.y,surround.r))
               *(1.0-smoothstep(lit.y,lit.z,surround.g));
    float3 p=toP3(sample.rgb/max(sample.a,1e-6)+gain*max(clippedLight.rgb,0.0));
    return float4(min(halationExposure(p,m0,m1,m2,saturation),halationMaxSourceExposure),1.0);
}

// ---- Measured clipped-highlight energy (MOV-158; HighlightEnergyMap.swift, Halation+MeasuredHighlights.swift) ----
// The scene S and a registered measurement of the true light T (working space, premultiplied) and its saturation mask
// (any channel over 0.5: the measurement hit its ceiling) → per pixel (w_T, w_T·saturated, w_S·max(S)), opaque, with
// w = smoothstep(energy.y, energy.z, brightest channel), the clipped weight of highlightClippedLight. That kernel gives
// w_S·S and w_T·T.
extern "C" float4 highlightMeasureWeights(coreimage::sample_t scene, coreimage::sample_t trueLight, coreimage::sample_t saturatedMask,
                                          float4 energy) {
    float3 s=scene.rgb/max(scene.a,1e-6), t=trueLight.rgb/max(trueLight.a,1e-6);
    float ws=smoothstep(energy.y,energy.z,max(s.x,max(s.y,s.z)));
    float wt=smoothstep(energy.y,energy.z,max(t.x,max(t.y,t.z)));
    bool saturatedHere=max(saturatedMask.r,max(saturatedMask.g,saturatedMask.b))>0.5;
    return float4(wt,saturatedHere?wt:0.0,ws*max(s.x,max(s.y,s.z)),1.0);
}
// Sampler kernel: cells (opaque; the grid's extent `frame`) averaged with their neighbours by the 3×3 tent
// (1, 2, 1) ⊗ (1, 2, 1), renormalized over the cells inside the frame. Opaque.
extern "C" float4 highlightCellTent(coreimage::sampler cells, float4 frame, coreimage::destination dest) {
    float2 d=dest.coord();
    float3 sum=float3(0.0);
    float total=0.0;
    for(int j=-1;j<=1;j++) {
        for(int i=-1;i<=1;i++) {
            float2 c=d+float2(float(i),float(j));
            if(c.x<frame.x || c.y<frame.y || c.x>=frame.x+frame.z || c.y>=frame.y+frame.w) continue;
            float w=float((2-abs(i))*(2-abs(j)));
            sum+=w*cells.sample(cells.transform(c)).rgb;
            total+=w;
        }
    }
    return float4(sum/max(total,1e-6),1.0);
}
// Smoothed cell sums A = Σw_T·T and (U = Σw_T, V = Σw_T·saturated) → (the cell's light Q = A/U relative to the clip
// level, lower-bound share): Q = clamp(A/U · limits.z, 0, limits.x) per channel where U > limits.y, else 0, limits.z =
// 1/clip level; share = V/U where U > limits.y, else 0. The share is in alpha, unpremultiplied (HighlightEnergyMap.image's
// layout; HighlightEnergyMap.cellLight).
extern "C" float4 highlightEnergyCells(coreimage::sample_t trueSums, coreimage::sample_t weights, float4 limits) {
    float u=weights.r;
    bool clipped=u>limits.y;
    float3 q=clipped?clamp(trueSums.rgb/u*limits.z,0.0,limits.x):float3(0.0);
    return float4(q,clipped?weights.g/u:0.0);
}
// Clipped light c (highlightClippedLight, maybe resampled; working space) and the measured map's light q (rgb, relative
// to the clip level at the measurement's white balance, sampled at the pixel) → the light the true light adds, opaque:
// max(w·L·q − c, 0) = w·max(L·q − S′, 0) per channel, with L the rows m0..m2 (the clip level × the white-balance transform)
// and w = smoothstep(energy.y, energy.z, brightest channel of c), the clipped weight of the developed light S′ wherever it
// clipped fully (Halation.addedLight). The measured light replaces Apple's rebuilt clipped light instead of scaling it.
extern "C" float4 highlightAddedLight(coreimage::sample_t clippedLight, coreimage::sample_t map, float4 m0, float4 m1, float4 m2,
                                      float4 energy) {
    float3 c=max(clippedLight.rgb,0.0);
    float w=smoothstep(energy.y,energy.z,max(c.x,max(c.y,c.z)));
    float3 light=float3(dot(m0.xyz,map.rgb),dot(m1.xyz,map.rgb),dot(m2.xyz,map.rgb));
    return float4(max(w*light-c,0.0),1.0);
}
// Scene light (working space, premultiplied) and the added light d (highlightAddedLight, maybe averaged down) → the true
// light p + t·d, t ≤ 1 the largest share that keeps the brightest channel within maxLight (Halation.maxTrueLight),
// premultiplied as the scene. The film kernels and halationSource both read it (Halation.trueLight).
extern "C" float4 highlightTrueLight(coreimage::sample_t sample, coreimage::sample_t added, float maxLight) {
    float a=sample.a;
    float3 p=sample.rgb/max(a,1e-6);
    float3 d=max(added.rgb,0.0);
    float room=max(maxLight-max(p.x,max(p.y,p.z)),0.0);
    float t=min(1.0,room/max(max(d.x,max(d.y,d.z)),1e-30));
    return float4((p+t*d)*a,a);
}
// Layer exposures M (halationSource of the true light) and E (halationSourceClipped), opaque, and the map (lower-bound share b in
// alpha) → per layer mix(M, max(M, E), b): where the measurement saturated, the larger of the measured and the estimated.
extern "C" float4 halationSourceLowerBound(coreimage::sample_t measured, coreimage::sample_t estimated, coreimage::sample_t map) {
    return float4(mix(measured.rgb,max(measured.rgb,estimated.rgb),map.a),1.0);
}
// Warp: destination coordinate → the source coordinate reflected at the edges of `extent` (x, y,
// width, height), repeating without end. Pixel centres map to pixel centres (edge pixels are
// mirrored, not repeated), so a uniform field stays uniform up to the border. An edge may also lie
// on a pixel centre (a halved odd size): that pixel is then the mirror's own and is not repeated.
extern "C" float2 mirroredEdges(float4 extent, coreimage::destination dest) {
    float2 period=2.0*extent.zw;
    float2 u=dest.coord()-extent.xy;
    float2 m=u-period*floor(u/period);
    return extent.xy+select(m,period-m,m>extent.zw);
}
// Sampler kernel: one pass of a Gaussian of `sigma` pixels along `step` ((1, 0) or (0, 1)), with the
// sampled weights exp(−i²/2σ²), |i| ≤ ⌈4σ⌉, normalised. Used below 4 px for the clipped-highlight surround, where
// CIGaussianBlur's width is off by up to 1.2% (measured).
extern "C" float4 gaussianPass(coreimage::sampler image, float2 step, float sigma, coreimage::destination dest) {
    int radius=int(ceil(4.0*sigma));
    float4 sum=float4(0.0);
    float total=0.0;
    for(int i=-radius;i<=radius;i++) {
        float w=exp(-float(i*i)/(2.0*sigma*sigma));
        sum+=w*image.sample(image.transform(dest.coord()+step*float(i)));
        total+=w;
    }
    return sum/total;
}
// Sampler kernel: one axis (`axis` (1, 0) or (0, 1)) of the tent-weighted resampling of `image` (its extent `frame`: x,
// y, width, height) to cells of `factor` pixels counted from the frame's origin: output cell X averages the pixels,
// all four channels, within `factor` of its centre (X + 0.5)·factor with weights 1 − |distance|/factor, normalized
// (edges included). Across the axis the output pixel reads the frame's pixel at the same index. Halation's working grid
// (opaque) and the clipped light (alpha: its soft-clip share, highlightClippedLight).
extern "C" float4 halationTentAverage(coreimage::sampler image, float4 frame, float factor, float2 axis, coreimage::destination dest) {
    float2 d=dest.coord();
    float centre=(floor(dot(d,axis))+0.5)*factor;
    int first=max(int(floor(centre-factor)),0), last=min(int(ceil(centre+factor)),int(dot(frame.zw,axis))-1);
    float2 across=(frame.xy+d)*(float2(1.0)-axis);
    float start=dot(frame.xy,axis);
    float4 sum=float4(0.0);
    float total=0.0;
    for(int x=first;x<=last;x++) {
        float w=max(1.0-abs(float(x)+0.5-centre)/factor,0.0);
        sum+=w*image.sample(image.transform(across+axis*(start+float(x)+0.5)));
        total+=w;
    }
    return sum/max(total,1e-6);
}
// Sampler kernel: the glow G (rgb per layer, opaque), `image` (the layer exposure on the working grid, reflected at its
// edges) convolved with the (2·radius + 1)² taps in `weights` (r = weight, unit sum; Halation.kernelWeights).
// Unclamped; the film kernels clamp G at 0.
extern "C" float4 halationConvolution(coreimage::sampler image, coreimage::sampler weights, float radius, coreimage::destination dest) {
    int n=int(radius);
    float2 c=dest.coord();
    float3 sum=float3(0.0);
    for(int j=-n;j<=n;j++) {
        for(int i=-n;i<=n;i++) {
            float w=weights.sample(weights.transform(float2(float(i+n),float(j+n))+0.5)).r;
            if(w>0.0) sum+=w*image.sample(image.transform(c+float2(float(i),float(j)))).rgb;
        }
    }
    return float4(sum,1.0);
}

// ---- Print grain (the looks' grain, MOV-162) ----
float grainValueNoise(float2 p, float seed, float shift) {
    float2 i=floor(p), f=fract(p);
    float2 u=f*f*(3.0-2.0*f);
    float a=seededHash(i,seed,shift), b=seededHash(i+float2(1,0),seed,shift), c=seededHash(i+float2(0,1),seed,shift),
          d=seededHash(i+float2(1,1),seed,shift);
    return mix(mix(a,b,u.x),mix(c,d,u.x),u.y);
}
// The looks' grain (Kernels+Grain.swift), judged by eye against the owner's film (artistic): the original two-octave value-noise grain (before MOV-162) on
// cube-root lightness with four changes, the owner's pick of 15 Nov 2026 (docs/DECISIONS.md). `PrintGrainTuning` mirrors the
// shape constants as its approved values (MOV-179).
// Softer specks: a third, coarser octave (cells 1.7× wider) in the noise, at most about 2 px at 2400 px.
constant float printGrainCoarseScale=1.0/1.7, printGrainCoarseWeight=0.7;
// Keeps the per-pixel spread of the three-octave noise equal to the original grain's two octaves: √(1.25 / (1.25 + 0.49)).
constant float printGrainCoarseNorm=0.847;
// Above this amount only the fine octaves grow, so a strong grain stays fine on smooth sky instead of turning mottled.
constant float printGrainCoarseKnee=0.45;
// Uneven specks: per-pixel gain 0.55 + 0.9·h² (h uniform), scaled back to unit RMS (1 / √0.794).
constant float printGrainSpeckBase=0.55, printGrainSpeckSpread=0.9, printGrainSpeckNorm=1.122;
// A hint of color: the layers' noise differs by 12% of the grain, so the grain stays neutral at whole-photo size.
constant float printGrainColorHint=0.12;
// Lightness grain per unit amount, on cube-root lightness (the original grain's value).
constant float printGrainStrength=0.045;
// Brings value noise (spread below that of a uniform −1…1 value) to about unit RMS (the original grain's value). The offsets added to `p`
// in printGrain only decorrelate the octaves and channels.
constant float printGrainNoiseGain=1.9;
// Film tone: rises out of black, strongest in dark mids, fading in highlights (shape by eye against the owner's film scans;
// artistic). Lightness ranges of the rise, the fall and the fade to white; the peak and how far the fall drops.
constant float2 printGrainToneRise=float2(.03,.25), printGrainToneFall=float2(.45,.92), printGrainToneTop=float2(.85,1.0);
constant float printGrainTonePeak=1.1, printGrainToneFallDepth=.6;
float printGrainTone(float L) {
    return smoothstep(printGrainToneRise.x,printGrainToneRise.y,L)
          *(printGrainTonePeak-printGrainToneFallDepth*smoothstep(printGrainToneFall.x,printGrainToneFall.y,L))
          *(1.0-smoothstep(printGrainToneTop.x,printGrainToneTop.y,L));
}
// Lab tone (MOV-179): `printGrainTone` with its shadow rise and highlight fall as arguments; a copy, so `printGrainTone`
// keeps its folded constants. At rise printGrainToneRise.y and fall printGrainToneFallDepth it is `printGrainTone`.
float printGrainToneShaped(float L, float shadowRise, float highlightFall) {
    return smoothstep(printGrainToneRise.x,shadowRise,L)
          *(printGrainTonePeak-highlightFall*smoothstep(printGrainToneFall.x,printGrainToneFall.y,L))
          *(1.0-smoothstep(printGrainToneTop.x,printGrainToneTop.y,L));
}
// Lab tone balance (MOV-179, artistic): tilts the tone toward the darks (balance < 0) or brights (> 0) by up to
// ±printGrainToneBalanceDepth across lightness printGrainToneBalanceLow…High; exactly 1 at balance 0.
constant float printGrainToneBalanceLow=0.2, printGrainToneBalanceHigh=0.8, printGrainToneBalanceDepth=0.8;
float printGrainToneBalance(float L, float balance) {
    float tilt=2.0*smoothstep(printGrainToneBalanceLow,printGrainToneBalanceHigh,L)-1.0;
    return max(1.0+balance*tilt*printGrainToneBalanceDepth,0.0);
}
// The grain's body, shared by `printGrain` and the lab's `printGrainLab`: a macro, not a function, because Metal's fast
// math folds constants differently once they pass through a function's parameters, and `printGrain` must expand to
// exactly the expressions it had before the lab kernel existed (bit-identical renders, MOV-179).
// Expects `sample`, `params` and `dest` in scope; `TONE` may read `L`, defined in the body.
#define PRINT_GRAIN_BODY(FINE_WEIGHT, COARSE_SCALE, COARSE_WEIGHT, COARSE_KNEE, COARSE_NORM, SPECK_BASE, SPECK_SPREAD, \
    SPECK_NORM, COLOR_HINT, STRENGTH, TONE) \
    float a=sample.a; \
    float3 rgb=sample.rgb/max(a,1e-6); \
    float Y=max(lumaSRGB(rgb),0.0); \
    float L=pow(Y,1.0/3.0); \
    float2 p=dest.coord()/params.y; \
    float seed=params.z; \
    float fine=(grainValueNoise(p,seed,0.0)+FINE_WEIGHT*grainValueNoise(p*2.03+17.0,seed,1.7))*printGrainNoiseGain; \
    float coarse=COARSE_WEIGHT*printGrainNoiseGain*grainValueNoise(p*COARSE_SCALE+53.0,seed,2.9); \
    float h=seededHash(floor(dest.coord()),seed,5.3)*.5+.5; \
    float speck=(SPECK_BASE+SPECK_SPREAD*h*h)*SPECK_NORM; \
    float unit=STRENGTH*params.w*TONE; \
    float n=(params.x*fine+min(params.x,COARSE_KNEE)*coarse)*COARSE_NORM*speck; \
    float3 m=float3(grainValueNoise(p+41.0,seed,0.0),grainValueNoise(p+83.0,seed,0.0),grainValueNoise(p+127.0,seed,0.0))*printGrainNoiseGain; \
    float3 color=(m-(m.x+m.y+m.z)/3.0)*COLOR_HINT*params.x; \
    float3 Lc=max(L+unit*(n+color),0.0); \
    float3 ratio=Y>1e-7 ? pow(Lc/max(L,1e-4),float3(3.0)) : float3(1.0); \
    return float4(rgb*ratio*a,a);
// Grain on the printed picture (working space, premultiplied → same). `params` = (amount, cell size in pixels, seed,
// amplitude correction for sub-pixel cells, in photos under 2400 px). Previews smaller than their photo: `printGrainPreview`.
extern "C" float4 printGrain(coreimage::sample_t sample, float4 params, coreimage::destination dest) {
    PRINT_GRAIN_BODY(.5, printGrainCoarseScale, printGrainCoarseWeight, printGrainCoarseKnee, printGrainCoarseNorm,
        printGrainSpeckBase, printGrainSpeckSpread, printGrainSpeckNorm, printGrainColorHint, printGrainStrength, printGrainTone(L))
}
// The lab build's and black-and-white film's grain (MOV-179, MOV-222, Kernels+LabGrain.swift): `printGrain` with its shape as arguments, grouped by meaning.
// `coarseShape` = (coarse octave weight, its norm, 1 / coarse cell scale, coarse knee); `speckShape` = (speck base,
// speck spread, their norm, fine octave weight); `tone` = (strength, tone balance −1…1, shadow rise, highlight fall);
// `colorHint` = the share of the grain that differs between layers. At the approved values it differs from
// `printGrain` by float rounding only.
extern "C" float4 printGrainLab(coreimage::sample_t sample, float4 params, float4 coarseShape, float4 speckShape, float4 tone,
    float colorHint, coreimage::destination dest) {
    PRINT_GRAIN_BODY(speckShape.w, coarseShape.z, coarseShape.x, coarseShape.w, coarseShape.y, speckShape.x, speckShape.y,
        speckShape.z, colorHint, tone.x,
        (printGrainToneShaped(L,tone.z,tone.w)*printGrainToneBalance(L,tone.y)))
}
#undef PRINT_GRAIN_BODY
// The grain (lightness + color) that `printGrain` gives the pixel centered at `e`, before its tone and strength. `params` as
// there; the shape arguments as in `printGrainLab`.
float3 printGrainField(float2 e, float4 params, float4 coarseShape, float4 speckShape, float colorHint) {
    float2 p=e/params.y;
    float seed=params.z;
    float fine=grainValueNoise(p,seed,0.0)+speckShape.w*grainValueNoise(p*2.03+17.0,seed,1.7);
    float coarse=coarseShape.x*grainValueNoise(p*coarseShape.z+53.0,seed,2.9);
    float h=seededHash(floor(e),seed,5.3)*.5+.5;
    float speck=(speckShape.x+speckShape.y*h*h)*speckShape.z;
    float n=(params.x*fine+min(params.x,coarseShape.w)*coarse)*coarseShape.y*speck;
    float3 m=float3(grainValueNoise(p+41.0,seed,0.0),grainValueNoise(p+83.0,seed,0.0),grainValueNoise(p+127.0,seed,0.0));
    return (n+(m-(m.x+m.y+m.z)/3.0)*colorHint*params.x)*printGrainNoiseGain;
}
// Grain on a preview smaller than its photo (working space, premultiplied → same; Kernels+PreviewGrain.swift, MOV-230):
// each pixel gets the mean grain of an even grid of the full-size photo's own pixels under it, as shrinking the export would.
// Every pixel's grid is shifted by up to half a photo pixel, or the two pixel grids beat: patches of sharp and soft grain.
// `params` = `printGrain`'s at full size; `sampling` = (full size / preview size, grid points per side).
extern "C" float4 printGrainPreview(coreimage::sample_t sample, float4 params, float2 sampling, float4 coarseShape,
    float4 speckShape, float4 tone, float colorHint, coreimage::destination dest) {
    float a=sample.a;
    float3 rgb=sample.rgb/max(a,1e-6);
    float Y=max(lumaSRGB(rgb),0.0);
    float L=pow(Y,1.0/3.0);
    int side=int(sampling.y);
    float2 pixel=dest.coord()-0.5;
    float2 shift=float2(seededHash(pixel,params.z,7.1),seededHash(pixel,params.z,8.9))*0.5;
    float3 grain=float3(0.0);
    for(int j=0;j<side;j++)
        for(int i=0;i<side;i++) {
            float2 e=(pixel+(float2(float(i),float(j))+0.5)/sampling.y)*sampling.x+shift;
            grain+=printGrainField(floor(e)+0.5,params,coarseShape,speckShape,colorHint);
        }
    grain/=sampling.y*sampling.y;
    float unit=tone.x*params.w*printGrainToneShaped(L,tone.z,tone.w)*printGrainToneBalance(L,tone.y);
    float3 Lc=max(L+unit*grain,0.0);
    float3 ratio=Y>1e-7 ? pow(Lc/max(L,1e-4),float3(3.0)) : float3(1.0);
    return float4(rgb*ratio*a,a);
}

// The lab build's isolated-effect view (MOV-179, Renderer+LabViews.swift; mirror `LabIsolatedEffect.view`): `flat` +
// `gain`·(`effectOn` − `effectOff`), both renders display light in the working space, opaque → opaque. Signed, which
// Core Image's CISubtractBlendMode is not (it clamps the difference at 0).
extern "C" float4 labDifference(coreimage::sample_t effectOn, coreimage::sample_t effectOff, float gain, float flat,
    coreimage::destination dest) {
    return float4(flat+gain*(effectOn.rgb-effectOff.rgb),1.0);
}

// Scan toning (ScanToning.swift; names match); artistic, see docs/ENGINE.md.
constant float3 scanShadowGain=float3(0.88,1.03,1.10);
constant float3 scanHighlightGain=float3(1.08,0.99,0.86);
constant float2 scanShadowLightness=float2(0.0,0.5);
constant float2 scanHighlightLightness=float2(0.5,0.95);
constant float scanBlackPoint=0.0015;
// Display-linear P3 c → gains by cube-root lightness, then the scanner's black point, clamped at 0.
float3 scanToned(float3 c, float amount) {
    float L=pow(max(lumaP3(c),0.0),1.0/3.0);
    float ws=1.0-smoothstep(scanShadowLightness.x,scanShadowLightness.y,L);
    float wh=smoothstep(scanHighlightLightness.x,scanHighlightLightness.y,L);
    float3 toned=c*(1.0+amount*((scanShadowGain-1.0)*ws+(scanHighlightGain-1.0)*wh));
    float bp=amount*scanBlackPoint;
    return max((toned-bp)/(1.0-bp),0.0);
}
// Displayed print (working space, premultiplied) → the same, scan-toned in display-linear P3.
extern "C" float4 scanToning(coreimage::sample_t s, float amount) {
    float a=s.a;
    return float4(fromP3(scanToned(toP3(s.rgb/max(a,1e-6)),amount))*a,a);
}

// ---- Color mixer (ColorMixer+Mixing.swift; names match); artistic, see docs/ENGINE.md, "Color mixer" ----
constant int mixerBandCount=8;
constant float mixerFirstCenter=25.0;  // ColorMixer.Band.red.centerDegrees
constant float mixerBandGaps[mixerBandCount]={25.0,55.0,37.0,53.0,60.0,45.0,40.0,45.0};  // ColorMixer.bandGaps
constant float mixerNeutralChroma=0.08;
constant float mixerGrayChroma=1e-5;
// How far a color with P3 offsets p/Y − 1 is from gray (ColorMixer.purity).
float mixerPurity(float3 offset) {
    float3 b=max(-offset,0.0); b*=b;
    return sqrt(sqrt(dot(b,b)));
}
// Scene light (working space, premultiplied) → the same with hue, saturation and luminance changed per color band.
// b0..b7, per band in hue order = (hue shift in degrees, hue curve slope, saturation, stops) (ColorMixer.effects).
extern "C" float4 colorMixer(coreimage::sample_t s, float4 b0, float4 b1, float4 b2, float4 b3,
                             float4 b4, float4 b5, float4 b6, float4 b7) {
    float a=s.a;
    float3 scene=toP3(s.rgb/max(a,1e-6));
    float3 p=max(scene,0.0), outside=scene-p;
    float Y=lumaP3(p);
    float3 lab=toLab(fromP3(p));
    float C=length(lab.yz);
    if(!(Y>0.0 && lab.x>0.0 && C>mixerGrayChroma*lab.x)) return s;
    // ColorMixer.effect(atHue:effects:): the band the hue is in, then a monotone cubic to the next band.
    float4 bands[mixerBandCount]={b0,b1,b2,b3,b4,b5,b6,b7};
    float along=atan2(lab.z,lab.y)*(180.0/M_PI_F)-mixerFirstCenter;
    along-=360.0*floor(along/360.0);
    int i=0;
    while(i+1<mixerBandCount && along>=mixerBandGaps[i]) { along-=mixerBandGaps[i]; i++; }
    float4 lower=bands[i], upper=bands[(i+1)%mixerBandCount];
    float gap=mixerBandGaps[i], t=along/gap;
    float4 effect=mix(lower,upper,smoothstep(0.0,1.0,t));
    effect.x+=gap*t*(1.0-t)*((1.0-t)*(lower.y-1.0)-t*(upper.y-1.0));
    if(all(effect.xzw==0.0)) return s;

    float turn=effect.x*(M_PI_F/180.0), c=cos(turn), n=sin(turn);
    float3 turned=toP3(fromLab(float3(lab.x,lab.y*c-lab.z*n,lab.y*n+lab.z*c)));
    float turnedY=lumaP3(turned);
    if(!(turnedY>0.0)) return s;
    float3 offset=turned/turnedY-1.0;
    float purity=mixerPurity(p/Y-1.0);
    float kept=min(purity/max(mixerPurity(offset),1e-6),1.0/max(-min(offset.x,min(offset.y,offset.z)),1e-6));
    float saturation=1.0+effect.z*(effect.z>0.0 ? 1.0-min(purity,1.0) : 1.0);
    float gain=exp2(effect.w*smoothstep(0.0,mixerNeutralChroma,C/lab.x));
    float3 mixed=gain*(Y*(1.0+offset*(kept*saturation))+outside*min(saturation,1.0));
    return float4(fromP3(mixed)*a,a);
}

// Clipped light through colorMixer, and before it (highlightClippedLight; alpha k·Σmax(c, 0)) → the mixed light with its
// soft-clip share k kept, so the mixer never changes how much of a lamp counts as clipped.
extern "C" float4 clippedLightMixed(coreimage::sample_t mixed, coreimage::sample_t clippedLight) {
    float3 m=max(mixed.rgb,0.0), c=max(clippedLight.rgb,0.0);
    return float4(mixed.rgb,clippedLight.a*(m.x+m.y+m.z)/max(c.x+c.y+c.z,1e-6));
}

// ---- Light leak (LightLeak.swift; names match); see docs/ENGINE.md, "Light leak" ----
// pcg4d (Jarzynski and Olano, "Hash Functions for GPU Rendering", JCGT 9(3), 2020): integer arithmetic only, so every
// device draws the same leak (LightLeak.pcg4d).
uint4 pcg4d(uint4 v) {
    v=v*1664525u+1013904223u;
    v.x+=v.y*v.w; v.y+=v.z*v.x; v.z+=v.x*v.y; v.w+=v.y*v.z;
    v^=v>>16u;
    v.x+=v.y*v.w; v.y+=v.z*v.x; v.z+=v.x*v.y; v.w+=v.y*v.z;
    return v;
}
constant uint lightLeakHashKey=0x4C65616Bu;
constant float frameWidthMillimetres=36.0;  // FilmLook.frameWidthMillimetres
constant float midGrayExposure=0.18;  // LightLeak.midGrayExposure
constant float raggedWavelengths[5]={16.0,6.0,2.5,1.0,0.4};
constant float raggedWeights[5]={0.35,0.3,0.12,0.08,0.06};
constant float hardnessWavelength=8.0;
constant float seamCellsPerMillimetre=0.12;
constant uint seamLane=16u;
constant uint hardnessLane=24u;
constant uint boundaryLane=32u;
// Uniform 0…1 of lattice point i in a lane, for the variation (pcg4d, integer exact).
float lightLeakHash(int i, uint lane, uint variation) {
    return float(pcg4d(uint4(as_type<uint>(i),variation,lane,lightLeakHashKey)).x)*(1.0/4294967296.0);
}
// Value noise: smoothstep between hashed lattice values.
float lightLeakNoise(float x, uint lane, uint variation) {
    float i=floor(x);
    return mix(lightLeakHash(int(i),lane,variation),lightLeakHash(int(i)+1,lane,variation),smoothstep(0.0,1.0,x-i));
}
// How far a ragged record's boundary moves at `along` (mm): 1D octaves at the wavelengths times `scale`, a function of
// along only, so a line across the boundary crosses it once: one fog body, no holes, no islands
// (LightLeak.boundaryDisplacement).
float lightLeakBoundary(float along, float ragged, float scale, uint lane, uint variation) {
    float b=0.0;
    for(uint o=0;o<5;o++) b+=ragged*raggedWeights[o]*2.0*(lightLeakNoise(along/(raggedWavelengths[o]*scale),boundaryLane+8u*lane+o,variation)-0.5);
    return b;
}
// The along-boundary direction for normal n: turned a quarter toward +x+y (LightLeak.tangent).
float2 lightLeakTangent(float2 n) {
    float2 t=float2(-n.y,n.x);
    return t.x+t.y<0.0 ? -t : t;
}
// One cause record (LightLeak.Record.rows) at frame point p (mm): its share of the peak, soft-limited against its
// ceiling at the peak exposure `peak`. r0 = (normal, offset c, penumbra); r1 = (band width, fall stops per mm away
// from the source, source d, strength); r2 = (along centre, along half width, fan, ragged amplitude); r3 = (period,
// seam variation, side, lane); r4 = (tail penumbra, penumbra variation, fall along the seam, its start); r5 =
// (ceiling exposure, ragged scale, window softness, 1 for a round spot). d = n·p − c is lit where d > 0.
float lightLeakRecord(float2 p, float4 r0, float4 r1, float4 r2, float4 r3, float4 r4, float4 r5, float peak, uint variation) {
    float along=dot(p,lightLeakTangent(r0.xy));
    float d=dot(p,r0.xy)-r0.z;
    float undisplaced=d;
    uint lane=uint(r3.w+0.5);
    if(r2.w>0.0) d+=lightLeakBoundary(along,r2.w,r5.y,lane,variation);
    if(r3.x>0.0) d-=r3.x*floor((d-r1.x*0.5)/r3.x+0.5);  // wrapped opposite the band's middle
    float penumbra=r0.w;
    if(r4.y>0.0) penumbra*=1.0+r4.y*2.0*(lightLeakNoise(along/hardnessWavelength,hardnessLane+lane,variation)-0.5);
    float e;
    if(r5.w>0.0) {  // a round spot
        float radius=length(float2(undisplaced-r1.x*0.5,along-r2.x));
        e=1.0-smoothstep(r1.x*0.5-r4.x*0.5,r1.x*0.5+r4.x*0.5,radius);
    } else {
        e=smoothstep(-penumbra*0.5,penumbra*0.5,d);
        if(r1.x>0.0) e*=1.0-smoothstep(r1.x-r4.x*0.5,r1.x+r4.x*0.5,d);
    }
    float body=r3.x>0.0 ? d : undisplaced;  // the ragged displacement moves the hard edge only
    e*=exp2(-r1.y*abs(r1.z-body));
    if(r2.y>0.0) {
        float half_=r2.y+r2.z*max(r1.z-body,0.0);
        e*=1.0-smoothstep(half_-r5.z*0.5,half_+r5.z*0.5,abs(along-r2.x));
    }
    if(r4.z!=0.0) e*=exp2(-abs(r4.z)*max(0.0,(along-r4.w)*sign(r4.z)));
    if(r3.y>0.0) e*=1.0-r3.y*lightLeakNoise(along*seamCellsPerMillimetre,seamLane+lane,variation);
    float v=r1.w*e;
    if(r5.x>0.0) v/=1.0+peak*v/r5.x;
    return v;
}
// Layer exposure of one side's field f: red the peak's share, green and blue shares from faint to strong over the
// onset stops of its own log exposure (LightLeak.layerExposure).
float3 leakLayerExposure(float f, float peak, float4 faint, float4 strong, float4 onset) {
    float E=peak*f;
    if(E<=0.0) return float3(0.0);
    float t=smoothstep(onset.x,onset.y,log2(E/midGrayExposure));
    return E*mix(faint.rgb,strong.rgb,t);
}
// Scene light (working space, premultiplied) → the same plus the leak's light (linear P3 = sensitivity⁻¹ · layer
// exposure). i0..i2: the inverse sensitivity's rows (i0.w the peak exposure, i1.w the variation); faint and strong
// shares per side (back, front, piped); onset stops; then six rows per record (LightLeak.maximumRecords = 4; a record
// of strength 0 adds nothing). Frame points are in mm over the frame (x, y, width, height), so every resolution gets
// the same leak. Cost: four record slots; a record takes 2 pcg4d hashes per noise sample (the fog's 5 boundary octaves,
// its hardness and seam: 14; other records at most 4), at most 26 per pixel (docs/ENGINE.md, "Costs").
extern "C" float4 lightLeak(coreimage::sample_t sample, float4 frame, float4 i0, float4 i1, float4 i2,
                            float4 backFaint, float4 backStrong, float4 frontFaint, float4 frontStrong,
                            float4 pipedFaint, float4 pipedStrong, float4 onset,
                            float4 a0, float4 a1, float4 a2, float4 a3, float4 a4, float4 a5,
                            float4 b0, float4 b1, float4 b2, float4 b3, float4 b4, float4 b5,
                            float4 c0, float4 c1, float4 c2, float4 c3, float4 c4, float4 c5,
                            float4 d0, float4 d1, float4 d2, float4 d3, float4 d4, float4 d5,
                            coreimage::destination dest) {
    float2 u=(dest.coord()-frame.xy)/frame.zw;
    float aspect=min(frame.z,frame.w)/max(frame.z,frame.w);
    float2 t=frame.z>=frame.w ? u : u.yx;
    float2 p=float2(t.x*frameWidthMillimetres,t.y*frameWidthMillimetres*aspect);
    uint variation=uint(i1.w);
    float4 rows[24]={a0,a1,a2,a3,a4,a5,b0,b1,b2,b3,b4,b5,c0,c1,c2,c3,c4,c5,d0,d1,d2,d3,d4,d5};
    // Records with a ceiling combine as a union under their side's highest ceiling C, C·(1 − Π(1 − E_i/C)), so the sum
    // stays see-through; the rest add (LightLeak.field).
    float3 ceiling=float3(0.0);
    for(uint k=0;k<4;k++) {
        if(rows[6*k+1].w<=0.0) continue;
        uint side=min(uint(rows[6*k+3].z+0.5),2u);
        ceiling[side]=max(ceiling[side],rows[6*k+5].x);
    }
    float3 added=float3(0.0), unlit=float3(1.0);
    for(uint k=0;k<4;k++) {
        float4 r1=rows[6*k+1];
        if(r1.w<=0.0) continue;
        float v=lightLeakRecord(p,rows[6*k],r1,rows[6*k+2],rows[6*k+3],rows[6*k+4],rows[6*k+5],i0.w,variation);
        uint side=min(uint(rows[6*k+3].z+0.5),2u);
        if(rows[6*k+5].x>0.0 && i0.w>0.0) unlit[side]*=1.0-i0.w*v/ceiling[side];
        else added[side]+=v;
    }
    float3 f=added+ceiling*(1.0-unlit)/max(i0.w,1e-30);
    float3 E=leakLayerExposure(f.x,i0.w,backFaint,backStrong,onset)+leakLayerExposure(f.y,i0.w,frontFaint,frontStrong,onset)
            +leakLayerExposure(f.z,i0.w,pipedFaint,pipedStrong,onset);
    float3 light=float3(dot(i0.xyz,E),dot(i1.xyz,E),dot(i2.xyz,E));
    return float4(sample.rgb+fromP3(light)*sample.a,sample.a);
}

// ---- Local tone (Highlights / Shadows), carried over from the GradingCore study ----
extern "C" float4 lightnessGuide(coreimage::sample_t s) {
    float3 rgb=s.rgb/max(s.a,1e-6);
    float L=pow(max(lumaSRGB(rgb),0.0),1.0/3.0);
    return float4(L,L,L,1);
}
// curve = (kShadow, pivotShadow, kHighlight, pivotHighlight); highlights/shadows in −1…1.
// Positive shadows lift, negative deepen; positive highlights pull down, negative brighten.
extern "C" float4 localTone(coreimage::sample_t s, coreimage::sample_t base,
                            float shadows, float highlights, float4 curve) {
    float3 rgb=s.rgb/max(s.a,1e-6);
    float Y=max(lumaSRGB(rgb),0.0);
    float Lp=pow(Y,1.0/3.0), Lb=clamp(base.r,0.0,1.0);
    float u=clamp(1.0-Lb/curve.y,0.0,1.0);
    float lift=shadows*curve.x*Lb*u*u;
    float y=1.0-Lb, v=clamp(1.0-y/curve.w,0.0,1.0);
    float pull=highlights*curve.z*y*v*v;
    float L=Lp+lift*(1.0-smoothstep(.60,1.0,Lp))-pull*smoothstep(.05,.35,Lp);
    float ratio=pow(max(L,0.0)/max(Lp,.02),3.0);
    return float4(rgb*ratio*s.a,s.a);
}
#endif // PRINT_STAGE_COPY

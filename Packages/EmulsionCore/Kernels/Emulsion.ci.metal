#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
using namespace metal;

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
float boundaryChroma(float L, float2 axis) {
    float lo=0, hi=.5;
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
float3 fitP3(float3 rgb) {
    float3 lab=toLab(rgb);
    lab.x=clamp(lab.x,0.0,1.0);
    float C=length(lab.yz);
    if (C<1e-6) return float3(lab.x*lab.x*lab.x);
    float2 axis=lab.yz/C;
    float Cb=boundaryChroma(lab.x,axis);
    float d=compressDistance(C/max(Cb,1e-6),.85,1.35,1.2);
    float3 p=clamp(toP3(fromLab(float3(lab.x,axis*min(d,1.0)*Cb))),0.0,1.0);
    return fromP3(p);
}

// ---- Photochemical film system (see FilmModel.swift; equations must match) ----
// Kernel-argument ABI (packed by FilmModel+Kernel.swift):
// m0..m2: layer sensitivity rows.
// toe = (toeExposure R, G, B log10, exposure EV + rating stops). toeR = (1/toeWidth R, G, B, 0).
// sh = (shoulderExposure R, G, B, 0). shR = (1/shoulderWidth R, G, B, 0).
// qt0..qt2, qs0..qs2: rows of printingDensity · diag(gamma · toeWidth) and printingDensity · diag(gamma ·
// shoulderWidth); the Swift packing folds gamma and the widths in, so the kernel needs no division.
// prt = (gammaR, gammaG, gammaB, range).
// misc = (paper dmin, Richards shape, saturation, highlight chroma retention).
// lights = printer lights (log10): calibrated + user + rating (FilmModel.ratingPrinterLights).
// d0..d2: print dye cross-absorption rows.
// Each extern "C" kernel packs these, once, into a FilmArgs (rows as float3) for the functions below.
// Display-referred kernels add ends = soft ends (kneeHigh, a, kneeLow, b) (see SoftEnds in
// FilmModel+Display.swift); displayToScene adds i0..i2, the rows of the inverse sensitivity;
// filmSystemRelative adds ends and then baseLights = the calibrated printer lights alone.
// Halation (filmSystem, filmSystemRelative): the scene sampler is followed by `glow` (halationConvolution: rgb = the glow G
// per layer R, G, B, before the exposure control). After the film arguments (for filmSystemRelative, after ends and
// baseLights) come k = returned light per layer (red, green, blue) and i0..i2 = rows of the inverse sensitivity (both
// packed by Halation.swift). filmSystemPlain and filmSystemRelativePlain (halation off) take the same arguments
// without glow, k and i0..i2. Grain is applied after the print (printGrain).
struct FilmArgs {
    float3 m0,m1,m2;
    float4 toe,toeR,sh,shR;
    float3 qt0,qt1,qt2,qs0,qs1,qs2;
    float4 prt,misc;
    float3 lights,d0,d1,d2;
};
FilmArgs filmArgs(float4 m0, float4 m1, float4 m2, float4 toe, float4 toeR, float4 sh, float4 shR,
                  float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2, float4 prt, float4 misc,
                  float4 lights, float4 d0, float4 d1, float4 d2) {
    FilmArgs f;
    f.m0=m0.xyz; f.m1=m1.xyz; f.m2=m2.xyz;
    f.toe=toe; f.toeR=toeR; f.sh=sh; f.shR=shR;
    f.qt0=qt0.xyz; f.qt1=qt1.xyz; f.qt2=qt2.xyz; f.qs0=qs0.xyz; f.qs1=qs1.xyz; f.qs2=qs2.xyz;
    f.prt=prt; f.misc=misc;
    f.lights=lights.xyz; f.d0=d0.xyz; f.d1=d1.xyz; f.d2=d2.xyz;
    return f;
}
float logistic(float x) { return 1.0/(1.0+exp(-x)); }
// log(1 + e^x) without overflow (see FilmModel.softplus).
float3 softplus(float3 x) { return max(x,0.0)+log(1.0+exp(-abs(x))); }

// Layer exposure (rgb = red, green, blue layer) of linear P3 light p, unclamped.
float3 layerExposure(float3 p, float3 m0, float3 m1, float3 m2) { return float3(dot(m0,p),dot(m1,p),dot(m2,p)); }
float3 layerExposure(float3 p, FilmArgs f) { return layerExposure(p,f.m0,f.m1,f.m2); }
// The Color control: saturation s about P3 luminance. Linear in p, so it commutes with blurring.
float3 saturated(float3 p, float s) { float Y=lumaP3(p); return Y+(p-Y)*s; }
// The lowest layer exposure (FilmModel.layerExposureFloor).
constant float layerExposureFloor=1e-7;
// log10 of layer exposure E relative to mid-gray, E clamped to layerExposureFloor.
float3 logExposure(float3 E) { return log10(max(E,float3(layerExposureFloor))/0.18); }
// Layer exposure with its halation: E′ = (E + k·glow)/(1 + k) (Halation.exposureWithHalation).
float3 exposureWithHalation(float3 E, float3 glow, float3 k) { return (E+k*glow)/(1.0+k); }

// What the layers receive from scene light p (linear P3): logE, their log exposure with halation,
// and q, the light they see (after the exposure control and saturation) with the halation's change
// of layer exposure carried back through the inverse sensitivity i0..i2 (q feeds highlight chroma
// retention). The glow G was computed without the exposure control (halationSource), so it is
// scaled by 2^EV here; negative lobes are clamped. With k = 0 the glow drops out exactly.
struct LayerExposure { float3 q; float3 logE; };
// Scene light p after the exposure control (toe.w) and the Color control's saturation (misc.z).
float3 exposedLight(float3 p, FilmArgs f) { return saturated(p*exp2(f.toe.w),f.misc.z); }
LayerExposure exposeLayers(float3 p, float3 glow, float3 k, float3 i0, float3 i1, float3 i2, FilmArgs f) {
    float3 q=exposedLight(p,f);
    float3 E=max(layerExposure(q,f),0.0);
    float3 halated=exposureWithHalation(E,max(glow,0.0)*exp2(f.toe.w),k);
    // Only the light halation adds is carried to q: where it lowers a layer's exposure (the core of
    // a small source), chroma retention would otherwise tint a clipped highlight.
    float3 dE=max(halated-E,0.0);
    return {q+float3(dot(i0,dE),dot(i1,dE),dot(i2,dE)),logExposure(halated)};
}

// Layer log exposure → displayed print (display-linear P3).
float3 filmRender(float3 logE, FilmArgs f) {
    // FilmModel.negativeDyeAmount through printingDensity, with gamma and the widths folded into qt and qs.
    float3 spt=softplus((logE-f.toe.xyz)*f.toeR.xyz), sps=softplus((logE-f.sh.xyz)*f.shR.xyz);
    float3 dNeg=float3(dot(f.qt0,spt),dot(f.qt1,spt),dot(f.qt2,spt))-float3(dot(f.qs0,sps),dot(f.qs1,sps),dot(f.qs2,sps));
    float3 logP=f.lights-dNeg;
    float3 kp=4.0*f.prt.xyz/f.prt.w;
    float3 dP=f.misc.x+f.prt.w*pow(float3(logistic(kp.x*logP.x),logistic(kp.y*logP.y),logistic(kp.z*logP.z)),float3(1.0/f.misc.y));
    float3 dPrint=float3(dot(f.d0,dP),dot(f.d1,dP),dot(f.d2,dP));
    float3 paper=float3(dot(f.d0,float3(f.misc.x)),dot(f.d1,float3(f.misc.x)),dot(f.d2,float3(f.misc.x)));
    return exp10(-(dPrint-paper));
}

// q (the light the layers see) and logE (their log exposure, see exposeLayers) → displayed print
// (display-linear P3) before the gamut fit: filmRender plus highlight chroma retention (misc.w),
// which blends bright saturated light toward a ratio-preserving rendering through the same neutral
// response (see FilmModel.render).
float3 filmPrint(float3 q, float3 logE, FilmArgs f) {
    float3 o=filmRender(logE,f);
    float m=max(max(q.x,q.y),max(q.z,layerExposureFloor));
    float w=f.misc.w*smoothstep(1.5,4.0,log2(m/0.18));
    if(w>0.0) {
        float g=filmRender(logExposure(layerExposure(float3(m),f)),f).y;
        o=mix(o,q*(g/m),w);
    }
    return o;
}

// Scene light (working space, premultiplied) and the halation glow → displayed print (working space), soft-mapped
// into P3.
extern "C" float4 filmSystem(coreimage::sample_t sample, coreimage::sample_t glow,
                             float4 m0, float4 m1, float4 m2,
                             float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                             float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2,
                             float4 k, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 p=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
    LayerExposure x=exposeLayers(p,glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 o=filmPrint(x.q,x.logE,f);
    return float4(fitP3(fromP3(o))*a,a);
}
// filmSystem with halation off: no glow sampler, k or i0..i2, so a look-only render doesn't pay for them.
// Matches filmSystem at k = 0 up to float rounding (HalationTests.halationZeroIsTheCleanRender).
extern "C" float4 filmSystemPlain(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2,
                                  float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                  float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2) {
    float a=sample.a;
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
    float3 q=exposedLight(toP3(sample.rgb/max(a,1e-6)),f);
    float3 logE=logExposure(max(layerExposure(q,f),0.0));
    float3 o=filmPrint(q,logE,f);
    return float4(fitP3(fromP3(o))*a,a);
}

// ---- Display-referred sources (see FilmModel+Display.swift; equations must match) ----
// Display white and black are given a finite scene estimate (FilmLook constants, mirrored here
// for the bisection bracket): engineering choices, not measurements.
constant float displayCeilingStops=4.0;
constant float displayFloorStops=-6.0;  // where the fitted toe still gives the print a slope (banding sweep)
constant float displaySearchMarginStops=0.5;
constant int displaySearchSteps=22;

// F_n: display-linear green of the calibrated print of a neutral scene `linear`, at zero edits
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

// Display-referred photo (display-linear, working space, premultiplied) → scene estimate (linear,
// working space, premultiplied). Per channel, bisection finds the neutral exposure v whose print
// equals the soft-ended display value; the layers are then given exactly v (s = sensitivity⁻¹·v).
extern "C" float4 displayToScene(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2,
                                 float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                 float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2,
                                 float4 ends, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 x=clamp(toP3(sample.rgb/max(a,1e-6)),0.0,1.0);
    float3 target=compressEnds3(x,ends);
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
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

// The edited print e (display-linear P3) of scene estimate s0 applied to the photo: the edited
// print's change from the zero-edit print (calibrated printer lights baseLights) carried onto the
// original display value (see FilmModel.relative). The ratio g carries the photo's offset from its
// print. Where g < 1 a lift lets a zero channel rise (desaturation): (1−g)²·d when brightening,
// (1−g)²·t·d·e/b when darkening, t = min(1, g/(1−g)²), so the slope through zero edits is
// continuous for g ≥ 0.382 and the result never falls below zero.
float3 printedRelative(float3 e, float3 s0, FilmArgs f, float4 ends, float3 baseLights) {
    // The zero-edit print: the calibrated printer lights alone (filmPrint takes the light already
    // exposed and saturated, so f's exposure and saturation don't enter).
    FilmArgs base=f; base.lights=baseLights;
    float3 E=max(layerExposure(s0,f),float3(layerExposureFloor));
    float3 bb=max(filmPrint(s0,logExposure(E),base),float3(1e-6));
    // Clamped to what the soft ends produce for display 0…1, so the inverse stays in 0…1 (the outer
    // clamp only removes rounding at the ends).
    float lo=compressEnds(0.0,ends), hi=compressEnds(1.0,ends);
    float3 photo=clamp(expandEnds3(clamp(neutralPrint3(E,base),lo,hi),ends),0.0,1.0);
    float3 g=photo/bb;
    float3 shortfall=(1.0-g)*(1.0-g);
    float3 d=e-bb;
    float3 t=select(float3(1.0),g/max(shortfall,float3(1e-12)),shortfall>g);
    float3 lift=select(shortfall*t*d*e/bb,shortfall*d,d>=0.0);
    return e*g+select(float3(0.0),lift,g<1.0);
}

// Scene estimate of a display-referred photo (linear working space, premultiplied) and the halation
// glow → displayed print (working space), soft-mapped into P3. The edited print's
// change from the zero-edit print is applied to the original display value, so zero edits
// reproduce the photo up to fitP3 (chroma above 85% of the P3 boundary is compressed); edit
// arguments as filmSystem, plus ends and the calibrated printer lights (baseLights). Halation
// enters the edited print only.
extern "C" float4 filmSystemRelative(coreimage::sample_t sample, coreimage::sample_t glow,
                                     float4 m0, float4 m1, float4 m2,
                                     float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                     float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2,
                                     float4 ends, float4 baseLights, float4 k, float4 i0, float4 i1, float4 i2) {
    float a=sample.a;
    float3 s0=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
    LayerExposure x=exposeLayers(s0,glow.rgb,k.xyz,i0.xyz,i1.xyz,i2.xyz,f);
    float3 e=filmPrint(x.q,x.logE,f);
    return float4(fitP3(fromP3(printedRelative(e,s0,f,ends,baseLights.xyz)))*a,a);
}
// filmSystemRelative with halation off (as filmSystemPlain).
extern "C" float4 filmSystemRelativePlain(coreimage::sample_t sample, float4 m0, float4 m1, float4 m2,
                                          float4 toe, float4 toeR, float4 sh, float4 shR, float4 qt0, float4 qt1, float4 qt2, float4 qs0, float4 qs1, float4 qs2,
                                          float4 prt, float4 misc, float4 lights, float4 d0, float4 d1, float4 d2,
                                          float4 ends, float4 baseLights) {
    float a=sample.a;
    float3 s0=toP3(sample.rgb/max(a,1e-6));
    FilmArgs f=filmArgs(m0,m1,m2,toe,toeR,sh,shR,qt0,qt1,qt2,qs0,qs1,qs2,prt,misc,lights,d0,d1,d2);
    float3 q=exposedLight(s0,f);
    float3 logE=logExposure(max(layerExposure(q,f),0.0));
    float3 e=filmPrint(q,logE,f);
    return float4(fitP3(fromP3(printedRelative(e,s0,f,ends,baseLights.xyz)))*a,a);
}

// ---- Input transforms: camera log / display encodings → working-space light ----
// Code values arrive untouched (the source image is created without color matching). Each curve
// below takes its formula's own input: 10-bit legal code / 1023 for S-Log3, LogC3 and V-Log, the
// BT.2100 signal E′ for the rest (see InputColorSpace.formulaTakesCodeValues).
// Constants: manufacturers' white papers (see ColorSpaces.swift, which mirrors this).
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
        return v<=0.155251141552511 ? (v-0.0729055341958355)/10.5402377416545 : min(exp2(v*17.52-9.72),65504.0);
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
    return float3(dot(m0.xyz,v),dot(m1.xyz,v),dot(m2.xyz,v));
}
// R′G′B′ code values (no color matching, alpha ignored) → working-space scene light, opaque.
extern "C" float4 inputTransform(coreimage::sample_t s, float4 r0, float4 r1, float4 r2, float curve,
                                 float4 m0, float4 m1, float4 m2) {
    return float4(samplesToWorking(float4(s.rgb,1.0),r0,r1,r2,curve,m0,m1,m2),1.0);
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
    return float4(halationExposure(toP3(sample.rgb/max(sample.a,1e-6)),m0,m1,m2,saturation),1.0);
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
// cube-root lightness with four changes, the owner's pick of 15 Nov 2026 (docs/DECISIONS.md).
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
// Grain on the printed picture (working space, premultiplied → same). `params` = (amount, cell size in pixels, seed,
// amplitude correction for sub-pixel cells, so a small preview and the full-size export carry matching grain).
extern "C" float4 printGrain(coreimage::sample_t sample, float4 params, coreimage::destination dest) {
    float a=sample.a;
    float3 rgb=sample.rgb/max(a,1e-6);
    float Y=max(lumaSRGB(rgb),0.0);
    float L=pow(Y,1.0/3.0);
    float2 p=dest.coord()/params.y;
    float seed=params.z;
    float fine=(grainValueNoise(p,seed,0.0)+.5*grainValueNoise(p*2.03+17.0,seed,1.7))*printGrainNoiseGain;
    float coarse=printGrainCoarseWeight*printGrainNoiseGain*grainValueNoise(p*printGrainCoarseScale+53.0,seed,2.9);
    float h=seededHash(floor(dest.coord()),seed,5.3)*.5+.5;
    float speck=(printGrainSpeckBase+printGrainSpeckSpread*h*h)*printGrainSpeckNorm;
    float unit=printGrainStrength*params.w*printGrainTone(L);
    float n=(params.x*fine+min(params.x,printGrainCoarseKnee)*coarse)*printGrainCoarseNorm*speck;
    float3 m=float3(grainValueNoise(p+41.0,seed,0.0),grainValueNoise(p+83.0,seed,0.0),grainValueNoise(p+127.0,seed,0.0))*printGrainNoiseGain;
    float3 color=(m-(m.x+m.y+m.z)/3.0)*printGrainColorHint*params.x;
    float3 Lc=max(L+unit*(n+color),0.0);
    float3 ratio=Y>1e-7 ? pow(Lc/max(L,1e-4),float3(3.0)) : float3(1.0);
    return float4(rgb*ratio*a,a);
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

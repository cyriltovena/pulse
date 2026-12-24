#include <metal_stdlib>
using namespace metal;

// A signed distance field. The surface joins round vessels like drops of
// the same liquid. Coordinates face the viewer with the apex down and right.
float join(float a, float b, float radius) {
    float h = max(radius - abs(a - b), 0.f);
    return min(a, b) - .25f * h * h / radius;
}

float tube(float3 p, float3 a, float3 b, float radius) {
    float3 axis = b - a;
    return length(p - a - axis * saturate(dot(p - a, axis) / dot(axis, axis))) - radius;
}

float chamber(float3 p, float3 center, float3 radii, float angle, float taper) {
    float3 v = p - center;
    v.xy = float2(dot(v.xy, float2(cos(angle), -sin(angle))),
                  dot(v.xy, float2(sin(angle),  cos(angle))));
    v /= radii;
    v.xz /= clamp(1.f - v.y * taper, .55f, 1.4f);
    return (length(v) - 1.f) * min(radii.x, min(radii.y, radii.z));
}

// A rounded groove follows the septum. Smaller arteries split off
// towards the right chamber. Fade them into the curved wall at the ends.
float artery(float2 p, float2 a, float2 b, float radius) {
    float2 v = b - a;
    float t = saturate(dot(p-a, v) / dot(v,v));
    float2 side = normalize(float2(v.y,-v.x));
    float bend = radius * (.86f * sin(t*3.14159f) - .45f*sin(t*6.28318f));
    float d = length(p - a - v*t - side*bend) / (radius * (1.f - .55f*t));
    return radius * .75f * exp(-1.6f*d*d) * (1.f-t) * smoothstep(0.f,.14f,t);
}

float relief(float2 p) {
    float t = saturate((p.y - .385f) / .485f);
    float x = .516f + .198f * sin(t * 2.45f) + .008f * sin(13.f * t);
    float d = (p.x - x) / (.021f - .011f*t);
    float ridge = .019f * exp(-1.55f*d*d) - .017f * exp(-.2f*d*d);
    float s = saturate((p.x-.134f)/.418f);
    float dy = p.y - (.368f + .093f * sin(2.53f*s));
    float arc = -.016f * exp(-dy*dy*440.f) + .017f * exp(-dy*dy*4600.f);
    ridge *= smoothstep(.34f, .43f, p.y) * (1.f-smoothstep(.71f,.868f,p.y));
    arc *= smoothstep(.13f,.26f,p.x)*(1.f-smoothstep(.46f,.58f,p.x));
    float branch = artery(p, {.619f,.479f}, {.528f,.729f}, .017f);
    branch += artery(p, {.674f,.558f}, {.753f,.666f}, .011f);
    branch += artery(p, {.382f,.445f}, {.288f,.607f}, .015f);
    branch += artery(p, {.600f,.560f}, {.468f,.616f}, .012f);
    branch += artery(p, {.355f,.512f}, {.393f,.592f}, .010f);
    return ridge + arc + branch;
}

float heartField(float3 p, float beat) {
    float low = smoothstep(.34f, .90f, p.y);
    // Ventricular shortening and torsion, followed by expansion of the arch.
    p.y += .045f * low * beat;
    p.x += (.11f * (p.x - .5f) + .014f * low) * beat;
    p.z += beat * (.18f * (p.x - .5f) * low - .022f);
    float body = chamber(p, {.545f,.590f,.016f}, {.267f,.329f,.232f}, .39f, .21f);
    float right = chamber(p, {.424f,.559f,.095f}, {.208f,.282f,.177f}, .66f, .26f);
    float d = join(body, right, .024f);
    d = join(d, chamber(p, {.229f,.401f,.045f}, {.132f,.168f,.163f}, .205f, .13f), .021f);
    d = join(d, chamber(p, {.748f,.392f,.035f}, {.122f,.146f,.134f}, -.54f, .22f), .041f);

    // Vena cava, aortic arch and its three rising branches.
    d = join(d, tube(p, {.23f,.334f,-.015f}, {.21f,.171f,-.015f}, .068f), .055f);
    float3 q = p - float3(.488f,.29f,.014f);
    float arch = length(float2(length(float2(q.x, min(q.y, 0.f))) - .118f, q.z)) - .070f;
    if (q.y > 0) arch = length(float3(abs(q.x) - .118f, max(q.y - .15f, 0.f), q.z)) - .070f;
    arch -= .006f * beat;
    arch = join(arch, tube(p, {.405f,.18f,.012f}, {.361f,.082f,.012f}, .038f), .021f);
    arch = join(arch, tube(p, {.484f,.144f,.011f}, {.481f,.052f,.011f}, .033f), .022f);
    arch = join(arch, tube(p, {.569f,.166f,.008f}, {.622f,.080f,.008f}, .036f), .021f);
    d = join(d, arch, .023f);
    float trunk = tube(p, {.445f,.366f,.187f}, {.556f,.249f,.161f}, .068f);
    trunk = join(trunk, tube(p, {.546f,.258f,.15f}, {.803f,.175f,.038f}, .05f), .052f);
    d = join(d, trunk, .031f);
    d = join(d, chamber(p, {.688f,.349f,.176f}, {.125f,.066f,.064f}, .85f, .23f), .029f);

    if (p.z > 0 && p.y > .31f) d -= relief(p.xy) * smoothstep(.08f,.18f,p.z);

    // The drop stretches at rest and retracts as the apex contracts.
    float3 top = {.672f, .853f, .004f};
    float3 end = {.671f, .955f - .038f * beat, .004f};
    float drip = join(tube(p, top, end, .018f), length(p - end) - .039f, .022f);
    return join(d, drip, .064f);
}

float highlight(float2 p, float2 size) {
    float2 r = abs(p / size);
    return 1.f - smoothstep(.68f, 1.08f, length(r * r));
}

float4 heart(float2 uv, float beat) {
    float3 p = float3(uv, .39f);
    for (int step = 0; step < 72; step++) {
        float d = heartField(p, beat);
        if (d < .00024f) break;
        p.z -= d * .80f;
        if (p.z < -.30f || step == 71) return 0.f;
    }
    const float3 dx = {.001f, 0, 0};
    float3 n = normalize(float3(heartField(p + dx.xyz, beat) - heartField(p - dx.xyz, beat),
                                heartField(p + dx.yxz, beat) - heartField(p - dx.yxz, beat),
                                heartField(p + dx.yzx, beat) - heartField(p - dx.yzx, beat)));
    float light = saturate(dot(n, normalize(float3(-.44f,-.76f,.47f))));
    float rim = pow(1.f - saturate(n.z), 2.4f);
    float ambient = saturate(heartField(p + .063f * n, beat) / .062f);
    float3 ruby = mix(float3(.26f,.001f,.022f), float3(.91f,.025f,.054f), .17f + .83f * light);
    ruby += float3(.205f,.008f,.016f) * saturate(p.z * 3.f) + float3(.09f,.008f,.01f) * beat;
    ruby *= .60f + .4f * ambient;
    // Reflections of a tilted studio softbox, a strip light and the red floor.
    float2 w = n.xy + float2(.38f - .04f * beat,.57f);
    w = float2(w.x - .25f * w.y, w.y + .25f * w.x);
    float shine = highlight(w, {.255f,.078f}) * .86f + highlight(w + float2(.205f,.019f), {.038f,.143f}) * .54f;
    shine += .44f * highlight(n.xy - float2(.76f,.227f), {.058f,.245f});
    shine += .33f * exp(-dot(w,w) * 16.f) + .26f * exp(-pow((n.y - .77f) * 11.f, 2.f));
    float2 bounce = (n.xy - float2(-.18f,.18f)) / float2(.51f,.27f);
    ruby.r += .115f * exp(-dot(bounce,bounce));
    ruby += float3(1,.89f,.81f) * shine * ambient + float3(.61f,.18f,.16f) * rim;
    return float4(saturate(ruby), 1.f);
}

// Render the phases at build time. Core Animation composites them at runtime.
kernel void renderHeart(texture2d<float, access::write> output [[texture(0)]],
                        uint2 pixel [[thread_position_in_grid]]) {
    uint side = output.get_height(), count = output.get_width() / side;
    float beat = float(pixel.x / side) / float(max(1u, count - 1));
    float2 corner = float2(pixel.x % side, pixel.y);
    float4 color = 0.f;
    for (float j = .25f; j < 1.f; j += .5f)
        for (float i = .25f; i < 1.f; i += .5f)
            color += heart((corner + float2(i,j)) / float(side), beat);
    output.write(color / 4.f, pixel);
}

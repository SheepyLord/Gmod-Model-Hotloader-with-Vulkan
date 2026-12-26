#include "damage_mesh.hpp"
#include "jobs.hpp"
#include <clipper.hpp>
#include <earcut.hpp>
#include <algorithm>
#include <tuple>
#include <cmath>

namespace mmd::damage::mesh {
using namespace ClipperLib;
void Brush::setRim(float fringe,float darkness) {
    // VertexLitGeneric does not reliably consume vertex colours. Share a
    // small number of material modulations across every impact on a part.
    const float strength=std::clamp(1-darkness,0.f,1.f)*7;
    for (size_t i=0;i<rim.size();++i) {
        const float t=float(i)/float(rim.size());
        rim[i]={fringe*(.14f+.91f*t),uint8_t(fringe>0?std::lround(strength*(1-t)):0)};
    }
}
struct Contours {
    // Stronger shades own their overlap with weaker ones. 8 is the hole.
    std::map<unsigned,Paths,std::greater<unsigned>> bands;
    size_t count = 0;
};
namespace {
constexpr int Scale = 1<<22;
const Path Whole{{0,0},{Scale,0},{0,Scale}};
constexpr unsigned Hole = 8;
constexpr unsigned Mixed = 9;

// In a dense mesh most of the faces reached by a shot lie entirely within
// one band. Test an enclosing disc against the outline, keeping the exact
// polygon work for the few faces crossing the boundary.
unsigned uniform(const Projected& f,const Brush& brush) {
    const auto& [a,b,c]=f.corners;
    const double x=(double(a.x)+b.x+c.x)/3,y=(double(a.y)+b.y+c.y)/3;
    const auto square=[](double v){return v*v;};
    double bound=0;
    bool within=true;
    for (auto p:f.corners) {
        bound=std::max(bound,square(p.x-x)+square(p.y-y));
        within &= p.along>=brush.start && p.along<=brush.end;
    }
    const double radius=std::sqrt(bound)+1e-7;
    const double distance=std::sqrt(x*x+y*y);
    if (distance>brush.reach+radius) return 0;
    if (!within) return Mixed;
    if (distance+radius<=brush.core) return Hole;
    if (radius>brush.reach*.5) return Mixed;
    auto side=[&](double width) {
        bool inside=false;
        double ax=brush.ring[0].radius+width, ay=0;
        for (size_t i=1; i<brush.ring.size(); ++i) {
            const auto& q=brush.ring[i];
            const double bx=q.x*(q.radius+width), by=q.y*(q.radius+width);
            const double dx=bx-ax,dy=by-ay;
            const double cross=dx*(y-ay)-dy*(x-ax);
            const double length2=dx*dx+dy*dy;
            if (square(cross)<=square(radius)*length2) {
                const double along=(x-ax)*dx+(y-ay)*dy;
                if ((along>=0&&along<=length2) || square(ax-x)+square(ay-y)<=square(radius) ||
                    square(bx-x)+square(by-y)<=square(radius)) return 0;
            }
            if ((ay>y)!=(by>y) && (cross>0)==(dy>0)) inside=!inside;
            ax=bx; ay=by;
        }
        return inside?1:-1;
    };
    int at=side(0);
    if (at>=0) return at?Hole:Mixed;
    for (auto band:brush.rim) if (band.shade) {
        at=side(band.width);
        if (at>=0) return at?band.shade:Mixed;
    }
    return 0;
}

std::shared_ptr<const Contours> solid(unsigned band) {
    static const auto full=[](){
        std::array<std::shared_ptr<const Contours>,8> all;
        for (unsigned i=1;i<all.size();++i) {
            auto c=std::make_shared<Contours>();
            c->bands[i].push_back(Whole);
            all[i]=std::move(c);
        }
        return all;
    }();
    return full[band];
}

// Each split is a half-plane in the triangle's own coordinates. Interpolate
// from the same side on both windings so edges shared across a seam meet.
struct Vertex {
    double x, y, depth, b, c;
};
struct Polygon {
    // Three original corners, two depth planes, at most seven angular
    // splits and five rim planes. Each adds at most one corner.
    std::array<Vertex, 24> p;
    unsigned n = 0;
    void add(const Vertex& v) { p[n++] = v; }
};
Vertex crossing(const Vertex& a, const Vertex& b, double da, double db) {
    const double t = da / (da - db);
    auto blend = [t](double a, double b) { return a + (b - a) * t; };
    return {blend(a.x,b.x), blend(a.y,b.y), blend(a.depth,b.depth), blend(a.b,b.b), blend(a.c,b.c)};
}
// Keep the nonnegative side in poly. A face exactly on a plane goes to one
// side only. This matters for a grazing shot down the edge of a folded sleeve.
template<class Distance>
void split(Polygon& poly, Polygon& outside, Distance distance) {
    outside.n = 0;
    if (poly.n < 3) return;
    bool positive=false, negative=false;
    for (unsigned i=0; i<poly.n; ++i) {
        const double d=distance(poly.p[i]);
        positive |= d>0;
        negative |= d<0;
    }
    if (!negative) return;
    if (!positive) {
        outside.n=poly.n;
        std::copy_n(poly.p.begin(),poly.n,outside.p.begin());
        poly.n=0;
        return;
    }
    Polygon kept;
    Vertex a = poly.p[poly.n-1];
    double da = distance(a);
    for (unsigned i=0; i<poly.n; ++i) {
        const Vertex& b = poly.p[i];
        const double db = distance(b);
        if ((da < 0 && db > 0) || (db < 0 && da > 0)) {
            const auto point = da > 0 ? crossing(a,b,da,db) : crossing(b,a,db,da);
            kept.add(point);
            outside.add(point);
        }
        if (db >= 0) kept.add(b);
        if (db <= 0) outside.add(b);
        a = b;
        da = db;
    }
    poly.n = kept.n;
    std::copy_n(kept.p.begin(), kept.n, poly.p.begin());
}
// The polygons are always relative to this face, in a bounded integer
// coordinate system. Quantize the intersections once, before merging the
// wedges, to give the same contact on both sides of an angular boundary.
void footprint(Paths& paths, const Polygon& poly) {
    if (poly.n<3) return;
    Path path;
    path.reserve(poly.n);
    for (unsigned i=0; i<poly.n; ++i) {
        const auto b=std::clamp(std::llround(poly.p[i].b*Scale),0ll,1ll*Scale);
        const auto c=std::clamp(std::llround(poly.p[i].c*Scale),0ll,Scale-b);
        path.emplace_back(b,c);
    }
    if (Area(path)>.5) paths.push_back(std::move(path));
}

struct Cutter {
    const Brush& brush;
    Budget& budget;
    Contours stamp;
    // When the face has area in the shot plane, map the complete outline
    // back to its barycentric coordinates. Adjacent wedges then cannot have
    // separate rounding at a radial edge near a corner of this face.
    bool outline(const Projected& f) {
        const auto& [a,b,c]=f.corners;
        const double bx=double(b.x)-a.x, by=double(b.y)-a.y;
        const double cx=double(c.x)-a.x, cy=double(c.y)-a.y;
        const double determinant=bx*cy-by*cx;
        const double size=std::max({std::abs(bx),std::abs(by),std::abs(cx),std::abs(cy),double(brush.reach)});
        if (!(std::abs(determinant)>1e-8*size*size)) return false;
        const double inverse=1./determinant;
        struct Weight {double b,c;};
        std::vector<Weight> points, clipped;
        points.reserve(brush.ring.size()+8);
        clipped.reserve(brush.ring.size()+8);
        auto trim=[&](auto distance) {
            if (points.size()<3) return;
            clipped.clear();
            auto from=points.back();
            double previous=distance(from);
            for (auto to:points) {
                const double current=distance(to);
                if ((previous<0 && current>0)||(previous>0 && current<0)) {
                    const double t=previous/(previous-current);
                    clipped.push_back({from.b+t*(to.b-from.b),from.c+t*(to.c-from.c)});
                }
                if (current>=0) clipped.push_back(to);
                from=to; previous=current;
            }
            clipped.swap(points);
        };
        auto depth=[&](Weight w){return a.along+w.b*(double(b.along)-a.along)+w.c*(double(c.along)-a.along);};
        auto ring=[&](double width,unsigned shade) {
            points.clear();
            for (size_t i=0; i+1<brush.ring.size(); ++i) {
                const auto& edge=brush.ring[i];
                const double x=edge.x*(edge.radius+width)-a.x, y=edge.y*(edge.radius+width)-a.y;
                points.push_back({(x*cy-y*cx)*inverse,(y*bx-x*by)*inverse});
            }
            trim([](Weight p){return p.b;});
            trim([](Weight p){return p.c;});
            trim([](Weight p){return 1-p.b-p.c;});
            trim([&](Weight p){return depth(p)-brush.start;});
            trim([&](Weight p){return brush.end-depth(p);});
            if (points.size()<3) return;
            Path path;
            path.reserve(points.size());
            for (const auto& p:points) {
                const auto u=std::clamp(std::llround(p.b*Scale),0ll,1ll*Scale);
                path.emplace_back(u,std::clamp(std::llround(p.c*Scale),0ll,Scale-u));
            }
            if (determinant<0) std::reverse(path.begin(),path.end());
            if (Area(path)>.5) stamp.bands[shade].push_back(std::move(path));
        };
        for (auto band:brush.rim) if (band.shade) ring(band.width,band.shade);
        ring(0,Hole);
        budget.work+=brush.ring.size();
        return true;
    }
    void arc(Polygon& poly,unsigned first,unsigned last) {
        if (poly.n<3 || budget.full) return;
        if (++budget.work>1048576) {budget.full=true;return;}
        Polygon other;
        if (last-first>1) {
            const unsigned mid=(first+last)/2;
            const auto& axis=brush.ring[mid];
            split(poly,other,[&](const Vertex& p){return p.x*axis.y-p.y*axis.x;});
            arc(poly,first,mid);
            arc(other,mid,last);
            return;
        }
        const auto& a=brush.ring[first];
        const auto& b=brush.ring[last];
        // A frayed tear is star-shaped around the ray, even at a grazing
        // angle. Within each wedge the boundary is a single straight line.
        auto outline=[&](double width,unsigned band) {
            const double ax=a.x*(a.radius+width),ay=a.y*(a.radius+width);
            const double bx=b.x*(b.radius+width),by=b.y*(b.radius+width);
            split(poly,other,[&](const Vertex& p){return (bx-ax)*(p.y-ay)-(by-ay)*(p.x-ax);});
            if (poly.n>=3) footprint(stamp.bands[band],poly);
        };
        for (auto it=brush.rim.rbegin();it!=brush.rim.rend();++it) if (it->shade) outline(it->width,it->shade);
        outline(0,Hole);
    }
    bool project(const Projected& f) {
        if (budget.work>1048576) { budget.full=true; return false; }
        if (outline(f)) return !stamp.bands.empty();
        // Looking exactly along a fold: the projection can collapse to a
        // line. Split the face by the angular planes without taking an inverse.
        Polygon poly,other;
        for (unsigned i=0; i<3; ++i) {
            const auto& v=f.corners[i];
            poly.add({v.x,v.y,v.along,double(i==1),double(i==2)});
        }
        split(poly,other,[&](const Vertex& p){return p.depth-brush.start;});
        split(poly,other,[&](const Vertex& p){return brush.end-p.depth;});
        if (poly.n<3) return false;
        split(poly,other,[](const Vertex& p){return p.y;});
        const auto half=unsigned(brush.ring.size()-1)/2;
        arc(poly,0,half);
        arc(other,half,half*2);
        std::erase_if(stamp.bands,[](const auto& item){return item.second.empty();});
        return !stamp.bands.empty();
    }
};

// Triangulate each island together with its holes. Earcut indices refer to
// the outer contour followed by each of its direct children.
bool triangulate(Face& face,const PolyNode& island,unsigned band) {
    using XY=std::array<double,2>;
    std::vector<std::vector<XY>> rings;
    std::vector<Point> points;
    auto ring=[&](const Path& path) {
        auto& coords=rings.emplace_back();
        coords.reserve(path.size());
        for (auto q:path) {
            coords.push_back({double(q.X),double(q.Y)});
            points.push_back({float(q.X)/Scale,float(q.Y)/Scale});
        }
    };
    ring(island.Contour);
    for (const auto* child:island.Childs) ring(child->Contour);
    const auto indices=mapbox::earcut<unsigned>(rings);
    for (size_t k=0; k+2<indices.size(); k+=3) {
        const auto a=points[indices[k]];
        auto b=points[indices[k+1]],c=points[indices[k+2]];
        const double cross=double(b.b-a.b)*(c.c-a.c)-double(b.c-a.c)*(c.b-a.b);
        if (std::abs(cross)<1e-13) continue;
        if (cross<0) std::swap(b,c);
        if (face.pieces.size()>=Budget::MaxPerFace) return false;
        face.pieces.push_back({{a,b,c},uint8_t(band)});
    }
    return true;
}

// Merge the new footprint with the saved outlines, not the triangulation
// from the previous hit. A burst then costs the length of its visible rim
// rather than all the intersections of earlier tessellations.
bool combine(Face& face,Contours& stamp,const Contours* prior,Budget& budget) {
    if (prior) for (const auto& [band,paths]:prior->bands) {
        auto& one=stamp.bands[band];
        one.insert(one.end(),paths.begin(),paths.end());
    }
    stamp.bands[0].push_back(Whole);
    auto out=std::make_shared<Contours>();
    for (const auto& [band,paths]:stamp.bands) {
        Clipper clip(ioStrictlySimple);
        if (!clip.AddPaths(paths,ptSubject,true)) continue;
        for (const auto& [_,stronger]:out->bands) clip.AddPaths(stronger,ptClip,true);
        PolyTree result;
        if (!clip.Execute(ctDifference,result,pftNonZero,pftNonZero)) return false;
        for (auto* node=result.GetFirst();node;node=node->GetNext()) {
            if (band) {
                out->count+=node->Contour.size();
                if (out->count>Budget::MaxPerFace*2) return false;
                out->bands[band].push_back(node->Contour);
            }
            if (band==Hole) face.open=true;
            else if (!node->IsHole() && !triangulate(face,*node,band)) return false;
        }
    }
    if (out->bands.empty()) return false;
    budget.work+=out->count;
    face.contours=std::move(out);
    return true;
}
struct Update {
    Face result;
    Budget cost;
    bool replace=false, hit=false;
};
void prepare(Update& update,const Projected& projection,const Brush& brush,const Face* old) {
    bool inside=true;
    for (const auto& v:projection.corners) {
        if (!std::isfinite(v.x) || !std::isfinite(v.y) || !std::isfinite(v.along)) return;
        inside &= v.along>=brush.start && v.along<=brush.end && v.x*v.x+v.y*v.y<=brush.core*brush.core;
    }
    auto& result=update.result;
    const auto band=inside ? Hole : uniform(projection,brush);
    if (!band) return;
    if (band==Hole) result.open=true;
    else if (band<Mixed && !old) {
        result.pieces.push_back({{Point{0,0},Point{1,0},Point{0,1}},uint8_t(band)});
        result.contours=solid(band);
    } else {
        Cutter cutter{brush,update.cost,{}};
        if (!cutter.project(projection) || update.cost.full) return;
        // A new shot can outlive an earlier hole that already took the whole face.
        if (old && old->open && old->pieces.empty()) {update.hit=true;return;}
        if (!combine(result,cutter.stamp,old?old->contours.get():nullptr,update.cost)) {
            update.cost.full=true;
            return;
        }
    }
    update.replace=update.hit=true;
}

bool commit(Layer& layer,uint32_t id,Update& update,Budget& budget) {
    budget.work+=update.cost.work;
    if (update.cost.full || budget.work>1048576) {budget.full=true;return false;}
    if (!update.replace) return update.hit;
    const auto existing=layer.faces.find(id);
    const bool fresh=existing==layer.faces.end();
    const auto* prior=fresh?nullptr:existing->second.contours.get();
    const size_t oldCount=fresh?0:existing->second.pieces.size(),oldEdges=prior?prior->count:0;
    auto& result=update.result;
    const size_t count=result.pieces.size(),edges=result.contours?result.contours->count:0;
    if (budget.pieces+count>Budget::MaxPieces+oldCount || budget.edges+edges>Budget::MaxPieces*2+oldEdges ||
        (fresh && budget.faces>=Budget::MaxFaces)) {
        budget.full=true;
        return false;
    }
    budget.pieces=budget.pieces+count-oldCount;
    budget.edges=budget.edges+edges-oldEdges;
    budget.faces+=fresh;
    layer.pieces=layer.pieces+count-oldCount;
    layer.edges=layer.edges+edges-oldEdges;
    layer.faces.insert_or_assign(id,std::move(result));
    return true;
}
}

std::vector<uint8_t> cut(Layer& layer,const Stroke& stroke,Budget& budget) {
    const auto& faces=stroke.faces;
    std::vector<uint8_t> hits(faces.size());
    if (faces.empty() || budget.full || !stroke.brush) return hits;
    const auto& brush=*stroke.brush;
    if (brush.ring.size()<5 || brush.ring.size()>129 || !(brush.ring.size()%2)) return hits;
    // A trace visits each face at most once. Workers read a stable layer
    // and produce independent edits. The owner applies them in trace order,
    // irrespective of pool size. Bound scratch space even on a large blast.
    constexpr size_t batch=512;
    for (size_t offset=0;offset<faces.size()&&!budget.full;offset+=batch) {
        const size_t n=std::min(batch,faces.size()-offset);
        std::vector<Update> updates(n);
        const auto& current=layer.faces;
        parallelFor(n,24,[&](size_t start,size_t end) {
            for (size_t i=start;i<end;++i) {
                const auto& f=faces[offset+i];
                const auto it=current.find(f.triangle);
                prepare(updates[i],f,brush,it==current.end()?nullptr:&it->second);
            }
        });
        for (size_t i=0;i<n&&!budget.full;++i)
            hits[offset+i]=commit(layer,faces[offset+i].triangle,updates[i],budget);
    }
    return hits;
}
size_t Layer::bytes() const {
    size_t total = faces.size()*(sizeof(Face)+sizeof(uint32_t)+4*sizeof(void*));
    for (const auto& [_,f]:faces) total += f.pieces.capacity()*sizeof(Piece);
    return total + edges*sizeof(IntPoint);
}
Geometry::Geometry(const Layer& layer,std::span<const unsigned> indices,uint32_t first,std::span<const uint8_t> lining) {
    std::array<size_t,8> counts{};
    affected.reserve(layer.faces.size());
    for (const auto& [id,face]:layer.faces) {
        affected.push_back(id);
        if (face.open) open.push_back(id);
        for (const auto& piece:face.pieces) ++counts[piece.shade];
        // Completely removed faces with no lining need no deformation.
        if (face.pieces.empty() && (id-first>=lining.size() || !lining[id-first])) continue;
        if (id<indices.size()/3) for (unsigned k=0;k<3;++k) vertices.push_back(indices[id*3+k]);
    }
    std::sort(vertices.begin(),vertices.end());
    vertices.erase(std::unique(vertices.begin(),vertices.end()),vertices.end());
    for (size_t i=0;i<counts.size();++i) cloth[i].reserve(counts[i]);
    for (const auto& [id,face]:layer.faces)
        for (const auto& piece:face.pieces) cloth[piece.shade].push_back({id,piece.corners});
}

} // namespace mmd::damage::mesh
